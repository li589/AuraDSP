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

    @Volatile
    private var activeOutput: String? = null

    private val lock = Any()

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
    fun chooseOutput(ctx: Context): String? = synchronized(lock) {
        try {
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
    fun canExclusive(ctx: Context): Boolean = synchronized(lock) {
        try {
            val am = audioManager(ctx)
            am.getStreamVolume(AudioManager.STREAM_MUSIC) > 0 &&
                chooseOutput(ctx) != null
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 进入独占用。[output] = notification / alarm。
     * 通知流：按媒体音量比例镜像（至少 1 格）并保存原值；
     * 闹钟流：不修改用户闹钟音量（避免影响真实闹钟），只校验可闻。
     * 两条路径都把媒体压零并读回校验；失败恢复原值。
     */
    fun mute(ctx: Context, output: String): Boolean = synchronized(lock) {
        // AND-27：active 复用必须核对 output——上一轮未恢复而输出流
        // 已换时假装成功，处理声会走错流且媒体音量状态对不上。
        if (active) return@synchronized activeOutput == output
        var origNotif = -1
        var origMusic = -1
        var notifChanged = false
        var musicChanged = false
        return@synchronized try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) return@synchronized false
            val music = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (music <= 0) {
                Log.w(TAG, "exclusive rejected: media volume is 0")
                return@synchronized false
            }
            origMusic = music
            val targetStream = if (output == "alarm") {
                AudioManager.STREAM_ALARM
            } else {
                if (dndBlocksNotification(ctx)) {
                    Log.w(TAG, "exclusive rejected: DND blocks notification")
                    return@synchronized false
                }
                AudioManager.STREAM_NOTIFICATION
            }
            if (am.isStreamMute(targetStream)) {
                Log.w(TAG, "exclusive rejected: target stream muted")
                return@synchronized false
            }
            origNotif = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
            if (targetStream == AudioManager.STREAM_NOTIFICATION) {
                val maxMusic = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    .coerceAtLeast(1)
                val maxNotif = am.getStreamMaxVolume(
                    AudioManager.STREAM_NOTIFICATION,
                ).coerceAtLeast(1)
                val targetNotif = ((music.toFloat() / maxMusic) * maxNotif)
                    .roundToInt()
                    .coerceIn(1, maxNotif)
                if (targetNotif != origNotif) {
                    am.setStreamVolume(
                        AudioManager.STREAM_NOTIFICATION, targetNotif, 0,
                    )
                    notifChanged = true
                }
            }
            val targetVolume = am.getStreamVolume(targetStream)
            if (targetVolume <= 0) {
                Log.w(TAG, "exclusive rejected: $output volume is 0")
                if (notifChanged && origNotif >= 0) {
                    runCatching {
                        am.setStreamVolume(
                            AudioManager.STREAM_NOTIFICATION, origNotif, 0,
                        )
                    }
                }
                return@synchronized false
            }

            // 同步落盘后再压零媒体流，确保即便在压零后立刻被杀也能由 restoreOnLaunch 还原。
            // AND-27：commit 失败 = 恢复依据没落盘，此时压零后被杀将
            // 永久停在 0——宁可回滚通知音量并拒绝独占。
            val committed = prefs(ctx).edit()
                .putInt(KEY_ORIG_MUSIC, music)
                .putInt(KEY_ORIG_NOTIF, origNotif)
                .putBoolean(KEY_NOTIF_CHANGED, notifChanged)
                .putString(KEY_OUTPUT, output)
                .putBoolean(KEY_MUTED, true)
                .commit()
            if (!committed) {
                Log.w(TAG, "exclusive rejected: marker commit failed")
                if (notifChanged && origNotif >= 0) {
                    runCatching {
                        am.setStreamVolume(
                            AudioManager.STREAM_NOTIFICATION, origNotif, 0,
                        )
                    }
                }
                return@synchronized false
            }
            am.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
            musicChanged = true

            val musicNow = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (musicNow != 0) {
                Log.w(TAG, "exclusive verify failed: media=$musicNow")
                restore(ctx)
                return@synchronized false
            }
            active = true
            activeOutput = output
            Log.i(
                TAG,
                "exclusive mute[$output]: media $music -> 0, " +
                    "notif $origNotif -> ${am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)}",
            )
            true
        } catch (e: Exception) {
            // 任何一步异常都回滚已改过的通知与媒体音量，避免半套残留
            runCatching {
                val am = audioManager(ctx)
                if (musicChanged && origMusic >= 0) {
                    am.setStreamVolume(AudioManager.STREAM_MUSIC, origMusic, 0)
                }
                if (notifChanged && origNotif >= 0) {
                    am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, origNotif, 0)
                }
            }
            prefs(ctx).edit()
                .putBoolean(KEY_MUTED, false)
                .putBoolean(KEY_NOTIF_CHANGED, false)
                .commit()
            active = false
            activeOutput = null
            Log.w(TAG, "exclusive mute failed: ${e.message}")
            false
        }
    }

    /** 恢复媒体/通知原始音量（幂等：无标记时什么都不做）。 */
    fun restore(ctx: Context) = synchronized(lock) {
        val p = prefs(ctx)
        if (!p.getBoolean(KEY_MUTED, false)) {
            active = false
            activeOutput = null
            return@synchronized
        }
        val origMusic = p.getInt(KEY_ORIG_MUSIC, -1)
        val notifChanged = p.getBoolean(KEY_NOTIF_CHANGED, false)
        val origNotif = p.getInt(KEY_ORIG_NOTIF, -1)
        // AND-27：恢复成功（写后读回核对）才清标记。失败时保留标记，
        // 下次 restore/restoreOnLaunch 还能重试——此前 finally 无条件
        // 清标记，setStreamVolume 一次失败媒体音量永久停在 0。
        var restored = true
        try {
            val am = audioManager(ctx)
            if (origMusic >= 0) {
                runCatching { am.setStreamVolume(AudioManager.STREAM_MUSIC, origMusic, 0) }
                if (am.getStreamVolume(AudioManager.STREAM_MUSIC) != origMusic) {
                    restored = false
                }
            }
            if (notifChanged && origNotif >= 0) {
                runCatching {
                    am.setStreamVolume(AudioManager.STREAM_NOTIFICATION, origNotif, 0)
                }
                if (am.getStreamVolume(AudioManager.STREAM_NOTIFICATION) != origNotif) {
                    restored = false
                }
            }
            Log.i(
                TAG,
                "exclusive restore: media -> $origMusic, notif restored=$notifChanged, ok=$restored",
            )
        } catch (_: Exception) {
            restored = false
        }
        if (restored) {
            p.edit()
                .putBoolean(KEY_MUTED, false)
                .putBoolean(KEY_NOTIF_CHANGED, false)
                .commit()
        } else {
            Log.w(TAG, "exclusive restore failed; marker kept for retry")
        }
        active = false
        activeOutput = null
        maintainFailures = 0
    }

    /** 启动兜底：上次进程死在独占捕获中，标记还在 → 先还原音量再继续。 */
    fun restoreOnLaunch(ctx: Context) = synchronized(lock) {
        if (prefs(ctx).getBoolean(KEY_MUTED, false)) {
            Log.w(TAG, "exclusive marker left by previous run; restoring volume")
            restore(ctx)
        }
    }

    /**
     * App 前台硬件音量键直调目标输出流（解决 STREAM_MUSIC 归零后按音量减无效的痛点）。
     */
    fun adjustVolume(ctx: Context, raise: Boolean): Boolean = synchronized(lock) {
        if (!active) return@synchronized false
        val out = activeOutput ?: return@synchronized false
        return@synchronized try {
            val am = audioManager(ctx)
            val stream = if (out == "alarm") {
                AudioManager.STREAM_ALARM
            } else {
                AudioManager.STREAM_NOTIFICATION
            }
            val cur = am.getStreamVolume(stream)
            val max = am.getStreamMaxVolume(stream).coerceAtLeast(1)
            val next = if (raise) (cur + 1).coerceAtMost(max) else (cur - 1).coerceAtLeast(1)
            am.setStreamVolume(stream, next, AudioManager.FLAG_SHOW_UI)
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 泵线程周期性调用，返回 false = 独占已失效且已恢复音量
     * （调用方必须停止捕获——继续混音就是双重音频）：
     *
     *  - 通知流路径：DND 开启 / 通知流被静音或音量归零 → 恢复并失效；
     *  - 闹钟流路径：闹钟流被静音或音量归零 → 恢复并失效；
     *  - 媒体音量被调离 0（用户按了音量键）→ 通知流路径镜像并压回 0。
     */
    /** maintain 连续异常计数（AND-27）：瞬时异常容忍，持续异常判失效。 */
    private var maintainFailures = 0

    fun maintain(ctx: Context, output: String): Boolean = synchronized(lock) {
        if (!active) return@synchronized false
        return@synchronized try {
            val am = audioManager(ctx)
            if (am.isVolumeFixed) {
                restore(ctx)
                return@synchronized false
            }
            val target = if (output == "alarm") {
                AudioManager.STREAM_ALARM
            } else {
                AudioManager.STREAM_NOTIFICATION
            }
            if (am.isStreamMute(target) ||
                am.getStreamVolume(target) <= 0 ||
                (output != "alarm" && dndBlocksNotification(ctx))
            ) {
                Log.i(TAG, "exclusive target unavailable; dropping output")
                restore(ctx)
                return@synchronized false
            }
            val media = am.getStreamVolume(AudioManager.STREAM_MUSIC)
            if (media > 0) {
                if (output != "alarm") {
                    val maxMusic = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                        .coerceAtLeast(1)
                    val maxNotif = am.getStreamMaxVolume(AudioManager.STREAM_NOTIFICATION)
                        .coerceAtLeast(1)
                    val curNotif = am.getStreamVolume(AudioManager.STREAM_NOTIFICATION)
                    // 仅小幅按键（1..2 格）按步增量；系统/蓝牙整段跳变则按比例同步，防止单向顶格
                    val targetVol = if (media <= 2) {
                        (curNotif + media).coerceIn(1, maxNotif)
                    } else {
                        ((media.toFloat() / maxMusic) * maxNotif)
                            .roundToInt()
                            .coerceIn(1, maxNotif)
                    }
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
            maintainFailures = 0
            true
        } catch (_: Exception) {
            // 单次探测失败按仍有效处理（不因瞬时异常打断独占）；但
            // AND-27：连续失败说明守护已瞎，继续报 true 会长期掩盖
            // 双重音频/无声——达阈值判失效并恢复音量。
            maintainFailures++
            if (maintainFailures >= 5) {
                Log.w(TAG, "exclusive maintain failing repeatedly; dropping")
                maintainFailures = 0
                restore(ctx)
                false
            } else {
                true
            }
        }
    }
}
