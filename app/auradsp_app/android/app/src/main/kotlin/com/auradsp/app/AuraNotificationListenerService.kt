// AuraNotificationListenerService.kt — 空的通知监听服务（2026-12-04）。
//
// Android 读取「当前播放曲目」（MediaSessionManager.getActiveSessions）要求
// 调用方是已启用的通知监听器。本服务不处理任何通知，只作为授权载体；
// 真正的媒体快照由 MediaSessionBridge 轮询。
package com.auradsp.app

import android.service.notification.NotificationListenerService

class AuraNotificationListenerService : NotificationListenerService()
