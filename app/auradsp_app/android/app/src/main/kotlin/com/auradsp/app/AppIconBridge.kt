package com.auradsp.app

import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap

/**
 * 会话列表应用图标（A-05 第 9 轮 owner 反馈）：仅在设备存在并已授予
 * 「获取应用列表」权限（小米/ HyperOS 的
 * `com.android.permission.GET_INSTALLED_APPS`）时加载应用 logo；
 * 权限不存在或未授予时返回空 map，UI 保持原有纯文字布局（不绕过权限
 * 读 APK，也不在无权限时尝试取图标）。
 */
object AppIconBridge {
    const val PERMISSION = "com.android.permission.GET_INSTALLED_APPS"
    private const val ICON_PX = 96

    private val cache = ConcurrentHashMap<String, String>()

    /** 设备是否定义了该权限（非 MIUI 设备没有此权限时 UI 不显示授权入口）。 */
    fun permissionAvailable(context: Context): Boolean = try {
        context.packageManager.getPermissionInfo(PERMISSION, 0)
        true
    } catch (_: Throwable) {
        false
    }

    fun permissionGranted(context: Context): Boolean = try {
        permissionAvailable(context) &&
            context.checkSelfPermission(PERMISSION) ==
            PackageManager.PERMISSION_GRANTED
    } catch (_: Throwable) {
        false
    }

    /** 返回 包名 → Base64(PNG)；无权限直接空 map，单包失败跳过。 */
    fun icons(context: Context, packages: List<String>): Map<String, String> {
        if (!permissionGranted(context)) return emptyMap()
        val pm = context.packageManager
        val out = LinkedHashMap<String, String>()
        for (raw in packages) {
            val pkg = raw.trim()
            if (pkg.isEmpty()) continue
            val cached = cache[pkg]
            if (cached != null) {
                out[pkg] = cached
                continue
            }
            val encoded = runCatching { encodeIcon(pm, pkg) }.getOrNull() ?: continue
            cache[pkg] = encoded
            out[pkg] = encoded
        }
        return out
    }

    private fun encodeIcon(pm: PackageManager, pkg: String): String? {
        val drawable = pm.getApplicationIcon(pkg)
        val bmp = Bitmap.createBitmap(ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(bmp)
            drawable.setBounds(0, 0, ICON_PX, ICON_PX)
            drawable.draw(canvas)
            val bos = ByteArrayOutputStream()
            if (!bmp.compress(Bitmap.CompressFormat.PNG, 100, bos)) return null
            return Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP)
        } finally {
            bmp.recycle()
        }
    }
}
