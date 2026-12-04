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
    private const val KEY_OUTPUT = "exclusive_output"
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
     * 选择独占输出流（2026-12-04 二修）。
     *
     * ACE 6T 真机：通知轨在通知流且未被 PortMute，但用户听不到——DND
     * （zen 非 ALL）会压制通知类播放。因此：
     *  - 通知流未被静音且 DND 未开启 → notification（音量可镜像）；
     *  - 否则 → alarm（闹钟流独立、DND 豁免、音量下限 1，用户实测未被静音）；
     *  - 两者都不可用 → null（拒绝独占，避免"有电平没声音"）。
     */
    fun chooseOutput(ctx: Context): String? = try {
        val am = audioManager(ctx)
        if (am.isVolumeFixed) {
            null
        } else {
            val dnd = dndBlocksNotification(ctx)
            val notifOk = !dnd && !am.isStreamMute(AudioManager.STREAM_NOTIFICATION)
            if (notifOk) {
                "notification"
            } else if (!am.isStreamMute(AudioManager.STREAM_ALARM) &&
                am.getStreamVolume(AudioManager.STREAM_ALARM) > 0
            ) {
                "alarm"
            } else {
                null
            }
        }
    } catch (_: Exception) {
        null
    }

    private fun dndBlocksNotification(ctx: Context): Boolean = try {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE)
            as android.app.NotificationManager
        nm.currentInterruptionFilter !=
            android.app.NotificationManager.INTERRUPTION_FILTER_ALL
    } catch (_: Exception) {
        false
    }

    /**
     * 独占前置检查（兼容旧调用）：存在可用输出流即可。
     * 注意「媒体音量 > 0」仍必须——否则压零后本来就没有声音。
     */
    fun canExclusive(ctx: Context): Boolean = try {
        val am = audioManager(ctx)
        am.getStreamVolume(AudioManager.STREAM_MUSIC) > 0 &&
            chooseOutput(ctx) != null
    } catch (_: Exception) {
        false
    }

    /**
     * 进入独占用。[output] = notification / alarm。
     * 通知流：按媒体音量比例镜像（至少 1 格）并保存原值；
     * 闹钟流：不修改用户闹钟音量（避免影响真实闹钟），只校验可闻。
     * 两条路径都把媒体压零并读回校验；失败恢复原值。
     */
    fun mute(ctx: Context, output: String): Boolean {
        if (active) return true
        return try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) return false
            val music = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (music <= 0) {
                Log.w(TAG, "exclusive rejected: media volume is 0")
                return false
            }
            val targetStream = if (output == "alarm") {
                AudioManager.STREAM_ALARM
            } else {
                AudioManager.STREAM_NOTIFICATION
            }
            if (am.isStreamMute(targetStream)) {
                Log.w(TAG, "exclusive rejected: target stream muted")
                return false
            }
            val origNotif = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
            var notifChanged = false
            if (targetStream == AudioManager.STREAM_NOTIFICATION) {
                val maxMusic = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    .coerceAtLeast(1)
                val maxNotif = am.getStreamMaxVolume(
                    AudioManager.STREAM_NOTIFICATION,
                ).coerceAtLeast(1)
                val targetNotif = ((music.toFloat() / maxMusic) * maxNotif)
                    .roundToInt()
                    .coerceIn(1, maxNotif)
                notifChanged = targetNotif != origNotif
                if (notifChanged) {
                    am.setStreamVolume(
                        AudioManager.STREAM_NOTIFICATION, targetNotif, 0,
                    )
                }
            }
            val targetVolume = am.getStreamVolume(targetStream)
            if (targetVolume <= 0) {
                Log.w(TAG, "exclusive rejected: $output volume is 0")
                if (notifChanged) {
                    am.setStreamVolume(
                        AudioManager.STREAM_NOTIFICATION, origNotif, 0,
                    )
                }
                return false
            }

            prefs(ctx).edit()
                .putInt(KEY_ORIG_MUSIC, music)
                .putInt(KEY_ORIG_NOTIF, origNotif)
                .putBoolean(KEY_NOTIF_CHANGED, notifChanged)
                .putString(KEY_OUTPUT, output)
                .putBoolean(KEY_MUTED, true)
                .apply()
            am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)

            val musicNow = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (musicNow != 0) {
                Log.w(TAG, "exclusive verify failed: media=$musicNow")
                restore(ctx)
                return false
            }
            active = true
            Log.i(
                TAG,
                "exclusive mute[$output]: media $music -> 0, " +
                    "notif $origNotif -> ${am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)}",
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
     *  - 通知流路径：DND 开启 / 通知流被系统静音 → 恢复并失效；
     *  - 闹钟流路径：闹钟流被静音 → 恢复并失效；
     *  - 媒体音量被调离 0（用户按了音量键）→ 通知流路径增量镜像，
     *    两条路径都重新压回 0。
     */
    fun maintain(ctx: Context, output: String): Boolean {
        if (!active) return false
        return try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) {
                restore(ctx)
                return false
            }
            val target = if (output == "alarm") {
                AudioManager.STREAM_ALARM
            } else {
                AudioManager.STREAM_NOTIFICATION
            }
            if (am.isStreamMute(target) ||
                (output != "alarm" && dndBlocksNotification(ctx))
            ) {
                Log.i(TAG, "exclusive target unavailable; dropping output")
                restore(ctx)
                return false
            }
            val media = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (media > 0) {
                if (output != "alarm") {
                    val maxNotif =
                        am.getStreamMaxVolume(AudioManager.STREAM_NOTIFICATION)
                    val targetVol =
                        (am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) + media)
                            .coerceAtMost(maxNotif)
                    am.setStreamVolume(
                        AudioManager.STREAM_NOTIFICATION, targetVol, 0,
                    )
                }
                am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
                Log.i(
                    TAG,
                    "exclusive volume-key mirror[$output]: media +$media, back to 0",
                )
            }
            true
        } catch (_: Exception) {
            // 单次探测失败按仍有效处理：真失效（restore 已发生）在下一轮会因
            // 目标流静音条件再判，不因一次瞬时异常就打断正在播音的独占
            true
        }
    }
}
