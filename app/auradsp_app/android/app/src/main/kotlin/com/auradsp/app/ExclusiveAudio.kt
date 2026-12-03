package com.auradsp.app

import android.content.Context
import android.media.AudioManager
import android.util.Log

/**
 * 独占模式的媒体音量守护（S1 定稿：媒体压零，处理音走 STREAM_NOTIFICATION）。
 *
 * 四条恢复路径全部经 [restore]（幂等）：停止捕获、服务销毁、泵异常中止、
 * 下次启动 [restoreOnLaunch]。任何路径都不允许把用户永久留在静音状态。
 *
 * 音量为 0 不算「被静音」（用户本来就没开媒体音量时也允许独占）。
 */
object ExclusiveAudio {
    private const val TAG = "AuraDSP"
    private const val PREFS = "auradsp_exclusive"
    private const val KEY_ORIG_MUSIC = "orig_music_volume"
    private const val KEY_MUTED = "muted_by_us"

    /** 当前是否由我们压着媒体音量（仅供服务判断，真值以 prefs 为准）。 */
    @Volatile
    var active: Boolean = false
        private set

    private fun audioManager(ctx: Context): AudioManager =
        ctx.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun prefs(ctx: Context) =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /**
     * 前置检查（S1 结论）：铃声正常、通知流未静音、通知音量 > 0。
     * 不满足时独占输出不可闻，调用方应回落混音而不是压零媒体流。
     */
    fun canExclusive(ctx: Context): Boolean = try {
        val am = audioManager(ctx)
        am.ringerMode == AudioManager.RINGER_MODE_NORMAL &&
            !am.isStreamMute(AudioManager.STREAM_NOTIFICATION) &&
            am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) > 0
    } catch (_: Exception) {
        false
    }

    /** 压零媒体流。先落盘原值与标记再改音量；重复调用无副作用。 */
    fun mute(ctx: Context): Boolean {
        if (active) return true
        return try {
            val am = audioManager(ctx)
            val orig = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            prefs(ctx).edit()
                .putInt(KEY_ORIG_MUSIC, orig)
                .putBoolean(KEY_MUTED, true)
                .apply()
            am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
            active = true
            Log.i(TAG, "exclusive mute: media $orig -> 0")
            true
        } catch (e: Exception) {
            // 没压成就不留标记，避免下次启动"恢复"出一个用户没设过的音量
            prefs(ctx).edit().putBoolean(KEY_MUTED, false).apply()
            Log.w(TAG, "exclusive mute failed: ${e.message}")
            false
        }
    }

    /** 恢复原媒体音量（幂等：无标记时什么都不做）。 */
    fun restore(ctx: Context) {
        val p = prefs(ctx)
        if (!p.getBoolean(KEY_MUTED, false)) {
            active = false
            return
        }
        try {
            val orig = p.getInt(KEY_ORIG_MUSIC, -1)
            if (orig >= 0) {
                audioManager(ctx).setStreamVolume(AudioManager.STREAM_MUSIC, orig, 0)
                Log.i(TAG, "exclusive restore: media -> $orig")
            }
        } catch (_: Exception) {
        } finally {
            p.edit().putBoolean(KEY_MUTED, false).apply()
            active = false
        }
    }

    /** 启动兜底：上次进程死在独占捕获中，标记还在 → 先还原音量再继续。 */
    fun restoreOnLaunch(ctx: Context) {
        if (prefs(ctx).getBoolean(KEY_MUTED, false)) {
            Log.w(TAG, "exclusive marker left by previous run; restoring volume")
            restore(ctx)
        }
    }

    /**
     * 泵线程周期性调用（≈1s 一次），返回 false = 独占已失效（调用方应把
     * exclusive 状态推回 Dart）：
     *
     *  - 铃声离开 NORMAL（切静音/振动）→ 恢复媒体音量，独占失效；
     *  - 媒体音量被调离 0（用户按了音量键）→ 增量镜像到通知音量，再压回 0，
     *    保持「音量键调处理音」的直觉，后台也成立。
     */
    fun maintain(ctx: Context): Boolean {
        if (!active) return false
        return try {
            val am = audioManager(ctx)
            if (am.ringerMode != AudioManager.RINGER_MODE_NORMAL) {
                Log.i(TAG, "ringer mode left NORMAL; dropping exclusive output")
                restore(ctx)
                return false
            }
            val media = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (media > 0) {
                val maxNotif = am.getStreamMaxVolume(AudioManager.STREAM_NOTIFICATION)
                val target = (am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) + media)
                    .coerceAtMost(maxNotif)
                am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, target, 0)
                am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
                Log.i(
                    TAG,
                    "exclusive volume-key mirror: media +$media -> notif $target, media back to 0",
                )
            }
            true
        } catch (_: Exception) {
            // 单次探测失败按仍有效处理：真失效（restore 已发生）在下一轮会因
            // 铃声条件再判，不因一次瞬时异常就打断正在播音的独占
            true
        }
    }
}
