package com.auradsp.app

import android.content.Context
import android.media.AudioManager
import android.util.Log
import kotlin.math.roundToInt

/**
 * 独占模式的音量守护（2026-12-04 重做）。
 *
 * 旧实现要求「铃声正常 + 通知音量 > 0」才允许独占；ACE 6T 实测 DND/静音下
 * 该条件恒为 false，捕获便静默回退混音（不压媒体音量）→ 原声与处理声重叠。
 *
 * 现口径：
 *  - 独占可用 = 音量可写（非 fixed）+ 通知流未被系统静音；
 *  - 进入独占用「媒体音量比例镜像」把通知音量抬到至少 1 格（保存原值），
 *    再把媒体压零并读回校验；任何一步失败 → 恢复原值并拒绝独占；
 *  - 停止/失效时恢复媒体与通知两条流的原始音量（幂等）。
 */
object ExclusiveAudio {
    private const val TAG = "AuraDSP"
    private const val PREFS = "auradsp_exclusive"
    private const val KEY_ORIG_MUSIC = "orig_music_volume"
    private const val KEY_ORIG_NOTIF = "orig_notification_volume"
    private const val KEY_NOTIF_CHANGED = "notification_changed"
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
     * 独占前置检查：音量可写 + 通知流未被系统静音 + 媒体音量 > 0。
     * 通知音量为 0 不再是拒绝条件——进入独占总会把它抬到可闻格位。
     */
    fun canExclusive(ctx: Context): Boolean = try {
        val am = audioManager(ctx)
        !am.isVolumeFixed &&
            !am.isStreamMute(AudioManager.STREAM_NOTIFICATION) &&
            am.getStreamVolume(AudioManager.STREAM_MUSIC) > 0
    } catch (_: Exception) {
        false
    }

    /**
     * 进入独占用：通知音量镜像媒体音量（至少 1 格），媒体压零并校验。
     * 返回 false = 独占不可用（已恢复原音量，未留下静音状态）。
     */
    fun mute(ctx: Context): Boolean {
        if (active) return true
        return try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) return false
            val music = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (music <= 0) {
                Log.w(TAG, "exclusive rejected: media volume is 0")
                return false
            }
            if (am.isStreamMute(AudioManager.STREAM_NOTIFICATION)) {
                Log.w(TAG, "exclusive rejected: notification stream is muted")
                return false
            }
            val origNotif = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
            val maxMusic = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                .coerceAtLeast(1)
            val maxNotif = am.getStreamMaxVolume(AudioManager.STREAM_NOTIFICATION)
                .coerceAtLeast(1)
            // 以媒体音量的比例映射到通知流，至少 1 格：独占时音量键的
            // 直觉音量应与原媒体音量一致，而不是通知流的旧格位。
            val targetNotif = ((music.toFloat() / maxMusic) * maxNotif)
                .roundToInt()
                .coerceIn(1, maxNotif)
            val notifChanged = targetNotif != origNotif

            prefs(ctx).edit()
                .putInt(KEY_ORIG_MUSIC, music)
                .putInt(KEY_ORIG_NOTIF, origNotif)
                .putBoolean(KEY_NOTIF_CHANGED, notifChanged)
                .putBoolean(KEY_MUTED, true)
                .apply()
            if (notifChanged) {
                am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, targetNotif, 0)
            }
            am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)

            val musicNow = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            val notifNow = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
            if (musicNow != 0 || notifNow <= 0) {
                Log.w(
                    TAG,
                    "exclusive verify failed: media=$musicNow notif=$notifNow",
                )
                restore(ctx)
                return false
            }
            active = true
            Log.i(
                TAG,
                "exclusive mute: media $music -> 0, notif $origNotif -> $notifNow",
            )
            true
        } catch (e: Exception) {
            prefs(ctx).edit().putBoolean(KEY_MUTED, false).apply()
            Log.w(TAG, "exclusive mute failed: ${e.message}")
            false
        }
    }

    /** 恢复媒体/通知原始音量（幂等：无标记时什么都不做）。 */
    fun restore(ctx: Context) {
        val p = prefs(ctx)
        if (!p.getBoolean(KEY_MUTED, false)) {
            active = false
            return
        }
        try {
            val am = audioManager(ctx)
            val origMusic = p.getInt(KEY_ORIG_MUSIC, -1)
            if (origMusic >= 0) {
                am.setStreamVolume(AudioManager.STREAM_MUSIC, origMusic, 0)
            }
            if (p.getBoolean(KEY_NOTIF_CHANGED, false)) {
                val origNotif = p.getInt(KEY_ORIG_NOTIF, -1)
                if (origNotif >= 0) {
                    am.setStreamVolume(
                        AudioManager.STREAM_NOTIFICATION, origNotif, 0,
                    )
                }
            }
            Log.i(
                TAG,
                "exclusive restore: media -> $origMusic, notif restored=" +
                    p.getBoolean(KEY_NOTIF_CHANGED, false),
            )
        } catch (_: Exception) {
        } finally {
            p.edit()
                .putBoolean(KEY_MUTED, false)
                .putBoolean(KEY_NOTIF_CHANGED, false)
                .apply()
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
     * 泵线程周期性调用（≈1s 一次），返回 false = 独占已失效且已恢复音量
     * （调用方必须停止捕获——继续混音就是双重音频）：
     *
     *  - 音量变成不可写 / 通知流被系统静音 → 恢复并失效；
     *  - 媒体音量被调离 0（用户按了音量键）→ 增量镜像到通知音量，再压回 0，
     *    保持「音量键调处理音」的直觉，后台也成立。
     */
    fun maintain(ctx: Context): Boolean {
        if (!active) return false
        return try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) {
                restore(ctx)
                return false
            }
            if (am.isStreamMute(AudioManager.STREAM_NOTIFICATION)) {
                Log.i(TAG, "notification stream muted; dropping exclusive output")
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
            // 通知流静音条件再判，不因一次瞬时异常就打断正在播音的独占
            true
        }
    }
}
