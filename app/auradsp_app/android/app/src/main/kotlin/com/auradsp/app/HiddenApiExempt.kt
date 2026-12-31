package com.auradsp.app

import android.util.Log
import java.lang.reflect.Method

/**
 * 隐藏 API 豁免（App 进程内）。
 *
 * Root 效果桥需要反射构造 `AudioEffect(UUID, UUID, priority, session)`；
 * 会话静音需要反射 `ServiceManager.getService` / `IBinder.dumpAsync` 与
 * 隐藏 Volume 效果 UUID。VMRuntime.setHiddenApiExemptions 是整表覆盖，
 * 多个调用方必须共用一份累计清单，否则后调用者会把前者的豁免冲掉。
 */
object HiddenApiExempt {
    private const val TAG = "AuraDSP"
    private val prefixes = LinkedHashSet<String>()
    private var installed = false

    @Synchronized
    fun ensure(vararg want: String) {
        var changed = false
        for (p in want) {
            if (prefixes.add(p)) changed = true
        }
        if (!changed && installed) return
        try {
            // 双重反射走 boot classloader 的 Class 方法，避免 Android 9+
            // hidden-API 限制拦截 VMRuntime.setHiddenApiExemptions 本身。
            val forName = Class::class.java.getDeclaredMethod("forName", String::class.java)
            val getDeclaredMethod = Class::class.java.getDeclaredMethod(
                "getDeclaredMethod",
                String::class.java,
                emptyArray<Class<*>>().javaClass,
            )
            val vmRuntime = forName.invoke(null, "dalvik.system.VMRuntime") as Class<*>
            val getRuntime = getDeclaredMethod.invoke(
                vmRuntime,
                "getRuntime",
                emptyArray<Class<*>>(),
            ) as Method
            val setHiddenApiExemptions = getDeclaredMethod.invoke(
                vmRuntime,
                "setHiddenApiExemptions",
                arrayOf<Class<*>>(Array<String>::class.java),
            ) as Method
            val runtime = getRuntime.invoke(null)
            setHiddenApiExemptions.invoke(runtime, prefixes.toTypedArray())
            installed = true
        } catch (t: Throwable) {
            Log.w(TAG, "hidden api exemption failed (${want.joinToString()}): ${t.message}")
        }
    }
}
