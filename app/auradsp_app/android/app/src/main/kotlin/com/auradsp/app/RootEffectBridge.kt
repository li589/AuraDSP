package com.auradsp.app

import android.media.audiofx.AudioEffect
import android.util.Log
import java.lang.reflect.Method
import java.util.UUID

/**
 * Root 经典模式的效果 attach 桥（B5c / M-A4）。
 *
 * 进程模型：AudioEffect 句柄由 App 进程创建，经 binder 让 AudioFlinger
 * 把效果实例挂到目标会话上；DSP 实际运行在 audioserver/效果 HAL 进程
 * （libauradsp_effect.so）。App 进程死亡 => 效果自动释放、恢复原声，
 * 不需要守护进程。
 *
 * session 0 = 全局后混音（经典模式）；>0 = 单会话（增强模式，B5d 用）。
 * 所有调用都可能阻塞（binder + 效果 HAL open），调用方放 IO 线程。
 */
object RootEffectBridge {
    private const val TAG = "AuraDSP"

    /** 标准 EQ 类型 UUID（与 ksu_module/post-fs-data.sh 的 xml 注入一致）。 */
    private val TYPE_UUID: UUID = UUID.fromString("0bed4300-ddd6-11db-8f34-0002a5d5c51b")

    /** AuraDSP 实现 UUID（hal/effect/Exports.cpp 的 impl UUID）。 */
    private val IMPL_UUID: UUID = UUID.fromString("a1c9d2e4-7f3b-4b8e-9d21-6e5a4c3b2f10")

    /** Named-parameter funnel id（hal Engine.h VendorParamId::kNamedParam）。 */
    private const val NAMED_PARAM_ID = 0x100

    private var effect: AudioEffect? = null
    private var session = -1
    @Volatile
    private var hiddenApiExempted = false

    /**
     * 模块部署探测：效果库是否已进 /vendor/lib64/soundfx。
     * 该目录全局可读（vendor_file），不需要 root 即可 stat——比
     * /data/adb/modules（应用无权访问）可靠。
     */
    fun effectLibPresent(): Boolean = try {
        java.io.File("/vendor/lib64/soundfx/libauradsp_effect.so").exists()
    } catch (_: Throwable) {
        false
    }

    private fun releaseLocked() {
        val e = effect ?: return
        effect = null
        session = -1
        try {
            e.enabled = false
        } catch (_: Throwable) {
        }
        try {
            e.release()
        } catch (t: Throwable) {
            Log.w(TAG, "root effect release failed: ${t.message}")
        }
    }

    private fun classify(t: Throwable): String = when (t) {
        is SecurityException -> "denied"
        is IllegalArgumentException -> "unsupported"
        is UnsupportedOperationException -> "unsupported"
        else -> "create_failed"
    }

    /**
     * `AudioEffect(UUID, UUID, int, int)` 是 @hide（SDK stub 只剩无参构造）。
     * 先经 VMRuntime 解除该类的 hidden API 限制，再反射构造——
     * 与 MiniAttach 在 app_process 里验证过的路径同源，只是对象落在
     * App 进程（效果句柄生命周期跟随本进程）。
     */
    private fun exemptHiddenApi() {
        if (hiddenApiExempted) return
        try {
            // Double-reflection (meta-reflection) executes via boot-classloader Class methods
            // so Android 9+ hidden-API enforcement does not block VMRuntime.setHiddenApiExemptions.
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
            setHiddenApiExemptions.invoke(runtime, arrayOf("Landroid/media/audiofx/AudioEffect;"))
            hiddenApiExempted = true
        } catch (t: Throwable) {
            Log.w(TAG, "hidden api exemption failed (will still try reflection): ${t.message}")
        }
    }

    private fun createEffect(sessionId: Int, priority: Int): AudioEffect {
        exemptHiddenApi()
        val ctor = AudioEffect::class.java.getDeclaredConstructor(
            UUID::class.java,
            UUID::class.java,
            Int::class.javaPrimitiveType,
            Int::class.javaPrimitiveType,
        )
        ctor.isAccessible = true
        return ctor.newInstance(TYPE_UUID, IMPL_UUID, priority, sessionId) as AudioEffect
    }

    /** 挂载效果并启用。同会话重复调用幂等（重新 enable）。 */
    @Synchronized
    fun attach(sessionId: Int, priority: Int): Map<String, Any?> {
        if (!effectLibPresent()) {
            return mapOf("attached" to false, "error" to "no_module")
        }
        effect?.let { e ->
            if (session == sessionId) {
                return try {
                    e.enabled = true
                    mapOf("attached" to true, "enabled" to true, "session" to sessionId)
                } catch (t: Throwable) {
                    releaseLocked()
                    mapOf("attached" to false, "error" to classify(t))
                }
            }
            releaseLocked()
        }
        return try {
            val e = createEffect(sessionId, priority)
            e.enabled = true
            effect = e
            session = sessionId
            Log.i(TAG, "root effect attached: session=$sessionId enabled=${e.enabled}")
            mapOf("attached" to true, "enabled" to e.enabled, "session" to sessionId)
        } catch (t: Throwable) {
            Log.w(TAG, "root effect attach failed: $t")
            mapOf("attached" to false, "error" to classify(t))
        }
    }

    @Synchronized
    fun detach() {
        releaseLocked()
        Log.i(TAG, "root effect detached")
    }

    @Synchronized
    fun setEnabled(enabled: Boolean): Boolean {
        val e = effect ?: return false
        return try {
            e.enabled = enabled
            true
        } catch (t: Throwable) {
            Log.w(TAG, "root effect setEnabled failed: ${t.message}")
            false
        }
    }

    /**
     * 参数下发（Root 经典参数通道 v1）：value 原样转发到效果 HAL 内引擎的
     * 同名参数（hal setNamedParam）。name 放参数区、值区只放 value：
     * 参数区 = [int32 0x100][u8 nameLen][name][补零到 4 对齐]。
     * 走 AudioEffect 的 @hide setParameter(byte[], byte[])——framework 会
     * 把它包成 legacy effect_param_t 塞进 AIDL VendorExtension 透传。
     * SDK 36 stub 已不含该方法，须反射；hidden API 豁免见 createEffect()。
     */
    @Synchronized
    fun setParam(name: String, value: ByteArray?): Boolean {
        val e = effect ?: return false
        return try {
            setParamBytesMethod.invoke(e, buildParamArea(name), value ?: ByteArray(0)) as Int ==
                AudioEffect.SUCCESS
        } catch (t: Throwable) {
            Log.w(TAG, "root effect setParam($name) failed: ${t.message}")
            false
        }
    }

    /** 参数回读：返回 value 区的 capacity 字节；失败返回 null。 */
    @Synchronized
    fun getParam(name: String, capacity: Int): ByteArray? {
        val e = effect ?: return null
        if (capacity <= 0) return null
        return try {
            val value = ByteArray(capacity)
            // JNI native_getParameter 成功时返回读回的 vsize（>0），失败返回负错误码。
            val rc = getParamBytesMethod.invoke(e, buildParamArea(name), value) as Int
            if (rc <= 0) return null
            if (rc < capacity) value.copyOf(rc) else value
        } catch (t: Throwable) {
            Log.w(TAG, "root effect getParam($name) failed: ${t.message}")
            null
        }
    }

    private fun int32LE(v: Int): ByteArray = byteArrayOf(
        (v and 0xFF).toByte(),
        ((v ushr 8) and 0xFF).toByte(),
        ((v ushr 16) and 0xFF).toByte(),
        ((v ushr 24) and 0xFF).toByte(),
    )

    /** 参数区：[int32 0x100][u8 nameLen][name UTF-8]，补零到 4 字节对齐。 */
    private fun buildParamArea(name: String): ByteArray {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        require(nameBytes.size in 1..255) { "param name length out of range" }
        val raw = 4 + 1 + nameBytes.size
        val psize = (raw + 3) and -4
        val out = ByteArray(psize)
        System.arraycopy(int32LE(NAMED_PARAM_ID), 0, out, 0, 4)
        out[4] = nameBytes.size.toByte()
        System.arraycopy(nameBytes, 0, out, 5, nameBytes.size)
        return out
    }

    private val setParamBytesMethod: Method by lazy {
        AudioEffect::class.java.getMethod(
            "setParameter", ByteArray::class.java, ByteArray::class.java)
    }

    private val getParamBytesMethod: Method by lazy {
        AudioEffect::class.java.getMethod(
            "getParameter", ByteArray::class.java, ByteArray::class.java)
    }

    @Synchronized
    fun status(): Map<String, Any?> {
        val e = effect
        var enabled = false
        if (e != null) {
            enabled = try {
                e.enabled
            } catch (_: Throwable) {
                false
            }
        }
        return mapOf(
            "attached" to (e != null),
            "enabled" to enabled,
            "session" to session,
        )
    }
}
