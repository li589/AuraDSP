package com.auradsp.app

import android.media.audiofx.DynamicsProcessing
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.util.concurrent.Executors

/**
 * 系统全局效果桥（2026-12-04）：Poweramp EQ 同款「全域等化」路径。
 *
 * 用系统内置 `DynamicsProcessing` AudioEffect 挂到 **session 0（全局输出混音）**
 * 就地处理：不捕获、不重放、无双重音频、无需 Shizuku/Root，仅依赖
 * MODIFY_AUDIO_SETTINGS。ACE 6T 实测 normal app 可挂（Poweramp EQ 的 DP
 * 效果链 client 即普通 uid）。
 *
 * 能力边界（必须诚实）：只能映射到 DP 的阶段——20 段 EQ（图形均衡 +
 * 低音增强近似 + 输入/输出增益）、3 段 MBC（压限器近似）、Limiter。
 * 混响/空间/卷积/电子管等自研效果在全局模式不参与。
 *
 * 与 Poweramp EQ / Wavelet 等同样使用 DynamicsProcessing 的应用互斥
 * （全局链会叠加两次 EQ）；attach 失败或叠加由 UI 如实提示。
 */
object SystemFxBridge {
    private const val TAG = "AuraDSP"
    private const val kEqBands = 20
    private const val kMbcBands = 3
    private const val kMinFreq = 20.0
    private const val kMaxFreq = 20000.0

    private val worker = Executors.newSingleThreadExecutor { r ->
        Thread(r, "auradsp-systemfx").apply { isDaemon = true }
    }
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var effect: DynamicsProcessing? = null

    fun isSupported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P

    /** 在系统效果线程串行执行，避免 setConfig 与 detach 竞态。 */
    fun run(task: () -> Map<String, Any?>, done: (Map<String, Any?>) -> Unit) {
        worker.execute {
            val result = try {
                task()
            } catch (t: Throwable) {
                Log.w(TAG, "systemfx task failed: ${t.message}")
                mapOf("ok" to false, "error" to (t.message ?: t.javaClass.simpleName))
            }
            mainHandler.post { done(result) }
        }
    }

    fun status(): Map<String, Any?> = mapOf(
        "ok" to true,
        "supported" to isSupported(),
        "attached" to (effect != null),
        "session" to 0,
    )

    /**
     * attach / 更新一体：首次调用创建 AudioEffect 并启用，之后每次重建 Config。
     * 参数来自 Dart 的当前效果镜像（全局模式只消费可映射子集）。
     */
    fun attachOrUpdate(params: Map<String, Any?>): Map<String, Any?> {
        if (!isSupported()) {
            return mapOf("ok" to false, "error" to "unsupported_api")
        }
        val stages = try {
            buildStages(params)
        } catch (t: Throwable) {
            return mapOf("ok" to false, "error" to "config_invalid: ${t.message}")
        }
        return try {
            var fx = effect
            if (fx == null) {
                val config = buildConfig(stages)
                fx = DynamicsProcessing(0, 0, config)
                if (!fx.enabled) {
                    fx.setEnabled(true)
                }
                if (!fx.hasControl()) {
                    fx.release()
                    return mapOf("ok" to false, "error" to "no_control")
                }
                effect = fx
                Log.i(TAG, "systemfx attached to session 0")
            } else {
                // 运行中更新：SDK 没有公开 setConfig，用分阶段 setter 就地更新
                // （band 数固定为 20/3，与创建时一致）。
                fx.setPreEqAllChannelsTo(stages.eq)
                fx.setMbcAllChannelsTo(stages.mbc)
                fx.setLimiterAllChannelsTo(stages.limiter)
            }
            mapOf(
                "ok" to true,
                "attached" to true,
                "enabled" to fx.enabled,
                "session" to 0,
            )
        } catch (t: Throwable) {
            Log.w(TAG, "systemfx attach failed: ${t.message}")
            try {
                effect?.release()
            } catch (_: Throwable) {
            }
            effect = null
            mapOf("ok" to false, "error" to (t.message ?: "attach_failed"))
        }
    }

    fun detach(): Map<String, Any?> {
        val fx = effect
        effect = null
        if (fx == null) return mapOf("ok" to true, "attached" to false)
        return try {
            try {
                fx.setEnabled(false)
            } catch (_: Throwable) {
            }
            fx.release()
            Log.i(TAG, "systemfx detached")
            mapOf("ok" to true, "attached" to false)
        } catch (t: Throwable) {
            Log.w(TAG, "systemfx detach failed: ${t.message}")
            mapOf("ok" to false, "error" to (t.message ?: "detach_failed"))
        }
    }

    // ------------------------------------------------------------------
    // Config 构建
    // ------------------------------------------------------------------

    private data class Stages(
        val eq: DynamicsProcessing.Eq,
        val mbc: DynamicsProcessing.Mbc,
        val limiter: DynamicsProcessing.Limiter,
    )

    private fun buildStages(params: Map<String, Any?>): Stages {
        val freqs = (params["freqs"] as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }
            ?: emptyList()
        val gains = (params["gains"] as? List<*>)?.mapNotNull { (it as? Number)?.toDouble() }
            ?: emptyList()
        val preamp = (params["preampDb"] as? Number)?.toDouble() ?: 0.0
        val bassOn = params["bassOn"] == true
        val bassGain = (params["bassGain"] as? Number)?.toDouble() ?: 0.0
        val bassCutoff = (params["bassCutoff"] as? Number)?.toDouble() ?: 120.0

        // 20 段固定对数中心频率：band 数与创建时的 Config 绑定，运行中
        // 只用分阶段 setter 更新，不允许因用户改均衡段数而改变 band 数。
        val centers = FloatArray(kEqBands) {
            val t = it.toDouble() / (kEqBands - 1)
            (kMinFreq * Math.pow(kMaxFreq / kMinFreq, t)).toFloat()
        }
        val eq = DynamicsProcessing.Eq(true, true, kEqBands)
        for (i in 0 until kEqBands) {
            var g = interpolateGain(freqs, gains, centers[i].toDouble())
            if (bassOn) {
                // 低音增强近似：以 bassCutoff 为中心的高斯权重叠加到 EQ 段。
                val oct = log2(centers[i].toDouble() / bassCutoff)
                val w = (1.0 - Math.abs(oct) / 1.5).coerceIn(0.0, 1.0)
                g += bassGain * w
            }
            g += preamp
            eq.setBand(
                i,
                DynamicsProcessing.EqBand(
                    true,
                    centers[i],
                    g.coerceIn(-18.0, 18.0).toFloat(),
                ),
            )
        }

        val compOn = params["compOn"] == true
        val threshold = (params["compThreshold"] as? Number)?.toFloat() ?: -18f
        val ratio = (params["compRatio"] as? Number)?.toFloat() ?: 4f
        val releaseMs = ((params["compTimeconstant"] as? Number)?.toDouble()
            ?: 0.14) * 1000.0
        val mbcCut = floatArrayOf(200f, 2000f, 8000f)
        val mbc = DynamicsProcessing.Mbc(true, compOn, kMbcBands)
        for (i in 0 until kMbcBands) {
            mbc.setBand(
                i,
                DynamicsProcessing.MbcBand(
                    true,
                    mbcCut[i],
                    20f, // attack ms
                    releaseMs.toFloat().coerceIn(20f, 500f),
                    ratio.coerceIn(1f, 20f),
                    threshold,
                    6f, // knee dB
                    -80f, // noise gate
                    1f, // expander ratio
                    0f,
                    0f,
                ),
            )
        }

        val limiterOn = params["limiterOn"] == true
        val limiter = DynamicsProcessing.Limiter(
            true,
            limiterOn,
            1, // linkGroup: stereo linked
            1f, // attack ms
            ((params["limiterReleaseMs"] as? Number)?.toFloat() ?: 60f)
                .coerceIn(1f, 1000f),
            20f, // ratio
            ((params["limiterThreshold"] as? Number)?.toFloat() ?: -1f)
                .coerceIn(-40f, 0f),
            0f, // post gain
        )
        return Stages(eq, mbc, limiter)
    }

    private fun buildConfig(stages: Stages): DynamicsProcessing.Config {
        val builder = DynamicsProcessing.Config.Builder(
            DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION,
            2, // channels
            true, kEqBands, // preEq
            true, kMbcBands, // mbc
            false, 0, // postEq
            true, // limiter stage in use（enabled 由 Limiter 自身控制）
        )
        builder.setPreEqAllChannelsTo(stages.eq)
        builder.setMbcAllChannelsTo(stages.mbc)
        builder.setLimiterAllChannelsTo(stages.limiter)
        return builder.build()
    }

    /** 在对数频率轴上按 (freq,gain) 节点线性插值；超出端点取端点值。 */
    private fun interpolateGain(
        freqs: List<Double>,
        gains: List<Double>,
        f: Double,
    ): Double {
        val n = minOf(freqs.size, gains.size)
        if (n == 0) return 0.0
        if (n == 1) return gains[0]
        // 节点按频率升序（模型侧是 log 网格）；防御性排序副本。
        val nodes = (0 until n)
            .map { freqs[it] to gains[it] }
            .sortedBy { it.first }
        if (f <= nodes.first().first) return nodes.first().second
        if (f >= nodes.last().first) return nodes.last().second
        for (i in 1 until nodes.size) {
            val (f1, g1) = nodes[i - 1]
            val (f0, g0) = nodes[i]
            if (f <= f0) {
                val lf = log2(f)
                val t = (lf - log2(f1)) / (log2(f0) - log2(f1))
                return g1 + (g0 - g1) * t
            }
        }
        return nodes.last().second
    }

    private fun log2(x: Double): Double = Math.log(x) / Math.log(2.0)
}
