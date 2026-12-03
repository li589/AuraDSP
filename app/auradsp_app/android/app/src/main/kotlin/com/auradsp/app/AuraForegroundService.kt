package com.auradsp.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.IBinder

/**
 * 前台服务骨架（M-A2）。
 *
 * 本阶段**只保活空转**：起一个 mediaPlayback 类型的前台服务与常驻通知，
 * 用来把进程优先级抬到不容易被系统回收的档位；不接任何音频通路。
 * M-A3 接入 MediaProjection 捕获后，本服务改为承载 AudioRecord/AudioTrack
 * 与 JNI 泵，通知文案也随真实状态（处理中/空闲/错误）改写。
 *
 * 状态全在 [State] 里：Dart 侧只关心「有没有在跑」，避免两端各自记状态。
 */
class AuraForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "auradsp_keepalive"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.auradsp.app.action.KEEPALIVE_START"
        const val ACTION_STOP = "com.auradsp.app.action.KEEPALIVE_STOP"

        /** 当前是否有实例在跑（Dart 侧 start 幂等判断用）。 */
        @Volatile
        var running: Boolean = false
            private set

        fun start(context: Context) {
            val intent = Intent(context, AuraForegroundService::class.java).apply {
                action = ACTION_START
            }
            context.startForegroundService(intent)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, AuraForegroundService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        startForeground(NOTIFICATION_ID, buildNotification())
        running = true
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    private fun createChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.notif_channel_name),
            // 保活通知不该打扰：LOW = 无声、不弹横幅，只在通知栏挂着
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.notif_channel_desc)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        // 点通知回到应用，不带任何数据（单 Activity，launchMode=singleTop）
        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_auradsp)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(getString(R.string.notif_keepalive_text))
            .setContentIntent(openApp)
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()
    }
}
