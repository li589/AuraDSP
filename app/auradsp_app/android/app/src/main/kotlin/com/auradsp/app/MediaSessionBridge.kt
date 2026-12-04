// MediaSessionBridge.kt — Android 媒体会话快照（歌词同步用，2026-12-04）。
//
// 通过 MediaSessionManager.getActiveSessions 读取正在播放的曲目，
// 需要用户授予「通知使用权」（AuraNotificationListenerService 已启用）。
// 输出与 Windows SMTC / Linux MPRIS 同构：title/artist/album/duration/
// position/playing。位置按 PlaybackState 的 lastPositionUpdateTime 外推，
// 避免只拿暂停瞬间的旧值导致歌词滞后。
package com.auradsp.app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.MediaMetadata
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.SystemClock
import android.provider.Settings

object MediaSessionBridge {
    /** 通知使用权是否已授予本应用。 */
    fun hasNotificationAccess(context: Context): Boolean {
        val enabled = Settings.Secure.getString(
            context.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        return enabled.split(":").any { flat ->
            ComponentName.unflattenFromString(flat)?.packageName == context.packageName
        }
    }

    /** 当前媒体快照；无会话时返回 granted=true 的空快照。 */
    fun status(context: Context): Map<String, Any?> {
        if (!hasNotificationAccess(context)) {
            return mapOf("granted" to false)
        }
        val manager = context.getSystemService(Context.MEDIA_SESSION_SERVICE)
            as? MediaSessionManager
            ?: return mapOf("granted" to true)
        val listener = ComponentName(context, AuraNotificationListenerService::class.java)
        val sessions = try {
            manager.getActiveSessions(listener)
        } catch (_: Exception) {
            emptyList()
        }
        val picked = sessions.firstOrNull { session ->
            session.playbackState?.state == PlaybackState.STATE_PLAYING &&
                metadataHasText(session.metadata)
        } ?: sessions.firstOrNull { metadataHasText(it.metadata) }
        if (picked == null) {
            return mapOf("granted" to true)
        }
        val metadata = picked.metadata ?: return mapOf("granted" to true)
        val playback = picked.playbackState
        val speed = playback?.playbackSpeed ?: 1f
        val position = if (playback != null) {
            if (playback.state == PlaybackState.STATE_PLAYING && speed > 0f) {
                playback.position +
                    ((SystemClock.elapsedRealtime() - playback.lastPositionUpdateTime) * speed)
                        .toLong()
            } else {
                playback.position
            }
        } else {
            0L
        }
        return mapOf(
            "granted" to true,
            "title" to metadata.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty(),
            "artist" to (
                metadata.getString(MediaMetadata.METADATA_KEY_ARTIST)
                    ?: metadata.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST)
                ).orEmpty(),
            "album" to metadata.getString(MediaMetadata.METADATA_KEY_ALBUM).orEmpty(),
            "duration" to metadata.getLong(MediaMetadata.METADATA_KEY_DURATION),
            "position" to position.coerceAtLeast(0L),
            "playing" to (
                playback?.state == PlaybackState.STATE_PLAYING ||
                    playback?.state == PlaybackState.STATE_BUFFERING
                ),
        )
    }

    /** 打开系统的「通知使用权」授权页。 */
    fun openSettings(context: Context) {
        try {
            context.startActivity(
                Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: Exception) {
        }
    }

    private fun metadataHasText(metadata: MediaMetadata?): Boolean {
        if (metadata == null) return false
        val title = metadata.getString(MediaMetadata.METADATA_KEY_TITLE).orEmpty()
        val artist = metadata.getString(MediaMetadata.METADATA_KEY_ARTIST).orEmpty()
        return title.isNotEmpty() || artist.isNotEmpty()
    }
}
