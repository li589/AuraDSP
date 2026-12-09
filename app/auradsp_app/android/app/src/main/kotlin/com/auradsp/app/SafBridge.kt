package com.auradsp.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * SAF 资源导入桥（M-A2）。
 *
 * Android 的选择器给的是 `content://` URI，引擎与 `ResourceGate` 都只认真实
 * 文件路径，所以这里做「选 → 拷进应用私有 cache → 回绝对路径」一件事：
 *
 *   1. `ACTION_OPEN_DOCUMENT`（不是 GET_CONTENT）：拿的是可长期读的授权，
 *      且由系统 DocumentsUI 提供统一体验；
 *   2. 拷贝前用 [OpenableColumns] 取展示名，拷贝后回给 Dart 做提示；
 *   3. [MAX_BYTES] 硬上限——IR/预设再大也不该几百兆，超限直接判失败并删半截文件
 *      （半截文件比没有文件更糟：`ResourceGate` 会当它是坏包）；
 *   4. 落地目录 `cacheDir/imports/`，系统可随时回收；Dart 侧负责把它搬进
 *      `filesDir` 的正式位置（见 `ResourceGate` 之后的落盘逻辑）。
 *
 * 同一时刻只允许一个待决请求（重复点选直接回 busy），避免 result 被覆盖。
 */
object SafBridge {

    const val CHANNEL = "com.auradsp/saf"
    const val REQUEST_OPEN_FILE = 4101

    /** 单文件导入上限：64 MiB（典型 IR/VST 预设远小于此）。 */
    const val MAX_BYTES: Long = 64L * 1024 * 1024

    private var pending: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()

    fun hasPending(): Boolean = pending != null

    fun openFile(
        activity: Activity,
        extensions: List<String>?,
        result: MethodChannel.Result,
    ) {
        if (pending != null) {
            result.error("busy", "another import is in progress", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // 扩展名（irs/vdc/eel/json）没法用 MIME 精确表达，统一 `*/*`，
            // 真正的白名单由 Dart 侧 ResourceGate.checkExtension 复查。
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, false)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (!extensions.isNullOrEmpty()) {
                putExtra("android.content.extra.SHOW_ADVANCED", true)
            }
        }
        pending = result
        try {
            activity.startActivityForResult(intent, REQUEST_OPEN_FILE)
        } catch (e: ActivityNotFoundException) {
            pending = null
            result.error("no_picker", "no document picker available", null)
        }
    }

    /** @return true 表示本次回调已被本桥消费。 */
    fun onActivityResult(
        activity: Activity,
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ): Boolean {
        if (requestCode != REQUEST_OPEN_FILE) return false
        val result = pending ?: return true
        pending = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            // 用户取消不是错误：回 null，Dart 侧当"没选"处理
            result.success(null)
            return true
        }

        val resolver = activity.contentResolver
        val name = displayName(resolver, uri)
        val mime = resolver.getType(uri)
        io.execute {
            try {
                val file = copyToCache(activity, resolver, uri, name)
                val payload = mapOf(
                    "path" to file.absolutePath,
                    "name" to name,
                    "size" to file.length(),
                    "mime" to (mime ?: ""),
                )
                activity.runOnUiThread { result.success(payload) }
            } catch (e: ImportTooLarge) {
                activity.runOnUiThread {
                    result.error("too_large", "file exceeds ${MAX_BYTES} bytes", null)
                }
            } catch (e: Exception) {
                activity.runOnUiThread {
                    result.error("copy_failed", e.message ?: "copy failed", null)
                }
            }
        }
        return true
    }

    private class ImportTooLarge : IOException("import too large")

    private fun displayName(resolver: ContentResolver, uri: Uri): String {
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val value = cursor.getString(idx)
                            if (!value.isNullOrBlank()) return sanitize(value)
                        }
                    }
                }
        } catch (_: Exception) {
            // 取不到名字不影响导入，落到 uri 尾段兜底
        }
        val tail = uri.lastPathSegment?.substringAfterLast('/') ?: "import"
        return sanitize(tail)
    }

    /** 只保留安全字符：避免 `../`、路径分隔符与控制字符进到 cache 目录；超长时尽量保留扩展名。 */
    private fun sanitize(raw: String): String {
        val cleaned = raw.trim().map { ch ->
            if (ch.isLetterOrDigit() || ch == '.' || ch == '-' || ch == '_') ch else '_'
        }.joinToString("")
        val trimmed = cleaned.trimStart('.')
        if (trimmed.isEmpty()) return "import"
        if (trimmed.length <= 96) return trimmed
        val dot = trimmed.lastIndexOf('.')
        if (dot > 0) {
            val ext = trimmed.substring(dot)
            if (ext.length in 2..16) {
                val stem = trimmed.substring(0, (96 - ext.length).coerceAtLeast(1))
                return (stem + ext).take(96)
            }
        }
        return trimmed.take(96)
    }

    private fun copyToCache(
        activity: Activity,
        resolver: ContentResolver,
        uri: Uri,
        name: String,
    ): File {
        val dir = File(activity.cacheDir, "imports").apply { mkdirs() }
        // 时间戳前缀防同名覆盖：同一文件连导两次不该互相顶掉（用户可能对比版本）
        val target = File(dir, "${System.currentTimeMillis()}_$name")
        var written = 0L
        resolver.openInputStream(uri).use { input ->
            if (input == null) throw IOException("cannot open input stream")
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    written += read
                    if (written > MAX_BYTES) {
                        output.flush()
                        target.delete()
                        throw ImportTooLarge()
                    }
                    output.write(buffer, 0, read)
                }
            }
        }
        if (written == 0L) {
            target.delete()
            throw IOException("empty file")
        }
        return target
    }
}
