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
        stop()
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
            return mapOf("error" to (e.message ?: "audio_track_failed"))
        }

        val out = track
        synchronized(lock) {
            val active = AtomicBoolean(true)
            toneSession = active
            audioTrack = out
            toneRunning = true
            val th = Thread({ toneLoop(out, active) }, "AuraDSP-TestTone")
            th.isDaemon = true
            th.start()
            toneThread = th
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
        val mp = MediaPlayer()
        return try {
            // prepare() 是阻塞 I/O：全程不持锁，避免主线程 status()/pause()
            // 被一次文件探测拖住（旧实现整个方法 @Synchronized）。
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build(),
            )
            mp.setDataSource(path)
            mp.prepare()
            stop()
            synchronized(lock) {
                mediaPlayer = mp
            }
            mp.start()
            mapOf("ok" to true)
        } catch (e: Exception) {
            synchronized(lock) {
                if (mediaPlayer === mp) mediaPlayer = null
            }
            try {
                mp.release()
            } catch (_: Exception) {
            }
            mapOf("error" to (e.message ?: "media_player_failed"))
        }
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
        val track: AudioTrack?
        val thread: Thread?
        val player: MediaPlayer?
        synchronized(lock) {
            toneRunning = false
            toneSession?.set(false)
            toneSession = null
            track = audioTrack
            audioTrack = null
            thread = toneThread
            toneThread = null
            player = mediaPlayer
            mediaPlayer = null
        }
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
