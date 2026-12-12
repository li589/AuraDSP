package com.auradsp.app

/**
 * 命名参数通道的入口限额（AND-18）。
 *
 * 上限与 HAL 侧 legacy 包的 vsize 上限对齐（AidlEffectBase.cpp
 * kLegacyParamMaxVsize = 4 MiB）：超过它 HAL 必然拒绝，先在入口挡住，
 * 避免大 capacity 直接进 ByteArray 分配、超长 name 在 buildParamArea
 * 抛错穿透 executor 使 MethodChannel 结果悬挂。
 */
internal object ParamGuard {
    const val MAX_NAME_BYTES = 255
    const val MAX_VALUE_BYTES = 4 * 1024 * 1024
    const val MAX_CACHE_ENTRIES = 512
    const val MAX_CACHE_BYTES = 8 * 1024 * 1024

    fun nameOk(name: String): Boolean {
        if (name.isEmpty()) return false
        val bytes = name.toByteArray(Charsets.UTF_8)
        if (bytes.size > MAX_NAME_BYTES) return false
        // 内嵌 NUL 会让 HAL 侧 c_str() 路由截断/伪装几何名，一律拒绝。
        return bytes.none { it == 0.toByte() }
    }

    fun valueOk(value: ByteArray?): Boolean =
        value == null || value.size <= MAX_VALUE_BYTES

    fun capacityOk(capacity: Int): Boolean = capacity in 1..MAX_VALUE_BYTES
}

/**
 * 最近一次 SET 参数的有界缓存（AND-18）：条数与总字节双上限，
 * 超限淘汰最旧条目；单条超过总上限直接拒绝入缓存（不淘汰全部陪葬）。
 * 调用方负责同步（RootEffectBridge 全部入口已 @Synchronized）。
 */
internal class BoundedParamCache(
    private val maxEntries: Int = ParamGuard.MAX_CACHE_ENTRIES,
    private val maxBytes: Int = ParamGuard.MAX_CACHE_BYTES,
) {
    private val map = LinkedHashMap<String, ByteArray>()
    private var totalBytes = 0

    val size: Int get() = map.size

    /** @return 是否入缓存。value 必须是调用方已拷贝的副本。 */
    fun put(name: String, value: ByteArray): Boolean {
        if (value.size > maxBytes) return false
        map.remove(name)?.let { totalBytes -= it.size }
        while (map.size >= maxEntries || totalBytes + value.size > maxBytes) {
            val eldest = map.entries.firstOrNull() ?: break
            map.remove(eldest.key)
            totalBytes -= eldest.value.size
        }
        map[name] = value
        totalBytes += value.size
        return true
    }

    fun snapshot(): List<Pair<String, ByteArray>> =
        map.entries.map { it.key to it.value }
}
