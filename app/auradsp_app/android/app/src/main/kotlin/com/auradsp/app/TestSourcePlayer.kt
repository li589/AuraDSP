// TestSourcePlayer.kt — Android 测试源直通播放（2026-12-04）。
//
// 背景：Android 的 App 进程没有本地音频输出设备，Dart isolate 的
// 测试源渲染循环不会出声。这里用系统播放器直通试听：
//   - 波形：AudioTrack（USAGE_MEDIA）+ 后台线程实时合成；
//   - 文件：MediaPlayer（wav/mp3 等系统解码器支持的格式）。
// 直通不经过本地 DSP；Root 经典模式 / 系统全局模式下仍会被系统效果处理。
package com.auradsp.app

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import java.util.Random
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin

object TestSourcePlayer {
    private const val SAMPLE_RATE = 48000
    private const val BLOCK_FRAMES = 256
    private const val STOP_JOIN_TIMEOUT_MS = 250L

    /** 只保护状态切换；AudioTrack/MediaPlayer 的阻塞调用一律在锁外做。 */
    private val lock = Any()
    private val generation = SourceOperationGeneration()

    private var audioTrack: AudioTrack? = null
    private var toneThread: Thread? = null
    /** 每次 startTone 独立的运行令牌，防止旧线程看到新会话的 running 复活。 */
    private var toneSession: AtomicBoolean? = null
    @Volatile private var toneRunning = false
    @Volatile private var shape = "sine"
    @Volatile private var freq = 440.0
    @Volatile private var sweep = false

    @Volatile private var mediaPlayer: MediaPlayer? = null

    fun startTone(shape: String, freq: Double, sweep: Boolean): Map<String, Any?> {
        val token: Long
        val previous: SourceResources
        synchronized(lock) {
            token = generation.next()
            previous = detachCurrentSourceLocked()
        }
        releaseSource(previous)
        this.shape = normalizeShape(shape)
        this.freq = freq.coerceIn(20.0, 20000.0)
        this.sweep = sweep

        var track: AudioTrack? = null
        try {
            val minBuf = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_STEREO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            val bufBytes = maxOf(minBuf, BLOCK_FRAMES * 2 * 2 * 4)
            track = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                        .build(),
                )
                .setBufferSizeInBytes(bufBytes)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            track.play()
        } catch (e: Exception) {
            try {
                track?.release()
            } catch (_: Exception) {
            }
            synchronized(lock) {
                if (generation.isCurrent(token)) toneRunning = false
            }
            return mapOf("error" to (e.message ?: "audio_track_failed"))
        }

        val out = track
        var stale = false
        synchronized(lock) {
            if (!generation.isCurrent(token)) {
                stale = true
            } else {
                val active = AtomicBoolean(true)
                toneSession = active
                audioTrack = out
                toneRunning = true
                val th = Thread({ toneLoop(out, active) }, "AuraDSP-TestTone")
                th.isDaemon = true
                th.start()
                toneThread = th
            }
        }
        if (stale) {
            // startTone 的硬件创建在锁外；期间 stop/startFile/新 startTone 已更新
            // 代际。迟到的 track 不得覆盖新源，也不能留着继续发声。
            try {
                out.stop()
            } catch (_: Exception) {
            }
            try {
                out.release()
            } catch (_: Exception) {
            }
            return mapOf("error" to "stale_operation")
        }
        return mapOf("ok" to true)
    }

    fun updateTone(shape: String, freq: Double, sweep: Boolean): Map<String, Any?> {
        if (!toneRunning) {
            return mapOf("error" to "not_tone")
        }
        this.shape = normalizeShape(shape)
        this.freq = freq.coerceIn(20.0, 20000.0)
        this.sweep = sweep
        return mapOf("ok" to true)
    }

    fun startFile(path: String): Map<String, Any?> {
        // 取代际与创建临时播放器后，prepare() 全程在锁外。ioExecutor 只串行化
        // 文件启动；主线程的 stop/startTone 不经过它，所以迟到的 prepare 必须
        // 在提交前重新校验令牌。
        val token = synchronized(lock) { generation.next() }
        val mp = MediaPlayer()
        try {
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            mp.setDataSource(path)
            mp.prepare()
        } catch (e: Exception) {
            // 当前代的新文件选择失败：旧源必须已经停止并清空，与 Dart 已显示
            // 的停止态一致。若令牌已过期，只能释放本次临时 mp，绝不能碰新源。
            val abandoned = synchronized(lock) {
                if (generation.isCurrent(token)) detachCurrentSourceLocked() else null
            }
            if (abandoned != null) releaseSource(abandoned)
            releasePlayer(mp)
            return mapOf("error" to (e.message ?: "media_player_failed"))
        }

        val previous: SourceResources?
        var stale = false
        synchronized(lock) {
            if (!generation.isCurrent(token)) {
                stale = true
                previous = null
            } else {
                previous = detachCurrentSourceLocked()
                mediaPlayer = mp
            }
        }
        if (stale) {
            releasePlayer(mp)
            return mapOf("error" to "stale_operation")
        }
        releaseSource(previous!!)
        var startError: Exception? = null
        var startStale = false
        var releaseNow = false
        synchronized(lock) {
            if (!generation.isCurrent(token) || mediaPlayer !== mp) {
                startStale = true
                /* 正常情况下 stop/startTone 已同时摘走并释放 mp；若只是更新的
                 * startFile 代际尚未提交，则它仍挂在 mediaPlayer 上，由这里
                 * 负责摘下，避免泄漏。 */
                if (mediaPlayer === mp) {
                    mediaPlayer = null
                    releaseNow = true
                }
            } else {
                try {
                    /* start() 通常只是异步提交、不做阻塞 prepare；与归属复核
                     * 同处一个临界区，stop 就不能在检查后、start 前 release。 */
                    mp.start()
                } catch (e: Exception) {
                    startError = e
                    mediaPlayer = null
                    releaseNow = true
                }
            }
        }
        if (releaseNow) releasePlayer(mp)
        if (startStale) return mapOf("error" to "stale_operation")
        if (startError != null) {
            return mapOf("error" to (startError.message ?: "media_player_failed"))
        }
        return mapOf("ok" to true)
    }

    fun pause() {
        val mp = mediaPlayer ?: return
        try {
            if (mp.isPlaying) mp.pause()
        } catch (_: Exception) {
        }
    }

    fun resume() {
        val mp = mediaPlayer ?: return
        try {
            if (!mp.isPlaying) {
                // PlaybackCompleted 状态下从头重播。
                val duration = mp.duration
                if (duration > 0 && mp.currentPosition >= duration - 50) {
                    mp.seekTo(0)
                }
                mp.start()
            }
        } catch (_: Exception) {
        }
    }

    fun seek(ratio: Double) {
        val mp = mediaPlayer ?: return
        try {
            val duration = mp.duration
            if (duration > 0) {
                mp.seekTo((duration * ratio.coerceIn(0.0, 1.0)).toInt())
            }
        } catch (_: Exception) {
        }
    }

    fun stop() {
        val previous = synchronized(lock) {
            generation.next()
            detachCurrentSourceLocked()
        }
        releaseSource(previous)
    }

    private class SourceResources(
        val track: AudioTrack?,
        val thread: Thread?,
        val player: MediaPlayer?,
    )

    /** 调用方持 [lock]：摘下当前源并让旧波形会话失效。 */
    private fun detachCurrentSourceLocked(): SourceResources {
        toneRunning = false
        toneSession?.set(false)
        toneSession = null
        val resources = SourceResources(audioTrack, toneThread, mediaPlayer)
        audioTrack = null
        toneThread = null
        mediaPlayer = null
        return resources
    }

    /** 阻塞/join/release 全部在锁外；只释放已经摘下的那一代资源。 */
    private fun releaseSource(resources: SourceResources) {
        val track = resources.track
        val thread = resources.thread
        // stop()（而非 pause+flush）会唤醒阻塞在 AudioTrack.write 的合成线程。
        try {
            track?.stop()
        } catch (_: Exception) {
        }
        try {
            track?.flush()
        } catch (_: Exception) {
        }
        if (thread != null && thread !== Thread.currentThread()) {
            thread.interrupt()
            try {
                thread.join(STOP_JOIN_TIMEOUT_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
        // 波形线程在 finally 里 stop/release 自己的 track；join 超时也不在这里
        // 二次释放，避免与仍在写的线程竞争（daemon 线程会随写超时退出）。
        releasePlayer(resources.player)
    }

    private fun releasePlayer(player: MediaPlayer?) {
        try {
            player?.stop()
        } catch (_: Exception) {
        }
        try {
            player?.release()
        } catch (_: Exception) {
        }
    }

    fun status(): Map<String, Any?> {
        val mp = mediaPlayer
        if (mp != null) {
            try {
                return mapOf(
                    "playing" to mp.isPlaying,
                    "duration" to mp.duration.toLong(),
                    "position" to mp.currentPosition.toLong(),
                )
            } catch (_: Exception) {
            }
        }
        return mapOf("playing" to toneRunning)
    }

    private fun toneLoop(track: AudioTrack, active: AtomicBoolean) {
        val buf = ShortArray(BLOCK_FRAMES * 2)
        var phase = 0.0
        var sweepPos = 0.0 // 0..20s 指数扫频（20Hz → 20kHz）
        val pink = FloatArray(7)
        val rnd = Random()
        try {
            while (active.get()) {
                val curShape = shape
                val curFreq = freq
                val curSweep = sweep
                for (i in 0 until BLOCK_FRAMES) {
                    val f = if (curSweep) {
                        val hz = 20.0 * 1000.0.pow(sweepPos / 20.0)
                        sweepPos += 1.0 / SAMPLE_RATE
                        if (sweepPos >= 20.0) sweepPos = 0.0
                        hz
                    } else {
                        curFreq
                    }
                    phase += f / SAMPLE_RATE
                    if (phase >= 1.0) phase -= 1.0
                    val v = when (curShape) {
                        "square" -> if (phase < 0.5) 1.0 else -1.0
                        "triangle" -> 4.0 * abs(phase - 0.5) - 1.0
                        "pink" -> pinkNoise(pink, rnd)
                        else -> sin(2.0 * PI * phase)
                    }
                    val s = (v * 0.28 * Short.MAX_VALUE)
                        .toInt()
                        .coerceIn(-32768, 32767)
                        .toShort()
                    buf[i * 2] = s
                    buf[i * 2 + 1] = s
                }
                val written = track.write(buf, 0, buf.size)
                if (written < 0) break
            }
        } catch (_: Exception) {
        } finally {
            try {
                track.stop()
            } catch (_: Exception) {
            }
            try {
                track.release()
            } catch (_: Exception) {
            }
        }
    }

    /** 轻量粉噪（Voss-McCartney 的 7 行近似）。 */
    private fun pinkNoise(state: FloatArray, rnd: Random): Double {
        var sum = 0.0
        for (i in state.indices) {
            if (rnd.nextInt(1 shl i) == 0) {
                state[i] = rnd.nextFloat() * 2f - 1f
            }
            sum += state[i]
        }
        return (sum / state.size) * 1.8
    }

    private fun normalizeShape(value: String): String =
        when (value) {
            "square", "triangle", "pink" -> value
            else -> "sine"
        }
}
