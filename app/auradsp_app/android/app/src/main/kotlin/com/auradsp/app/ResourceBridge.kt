package com.auradsp.app

import android.content.Context
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.util.zip.ZipInputStream

/**
 * 资源包解包桥（Android M-A2 第一步）。
 *
 * 为什么放在原生侧：Flutter assets 里的 zip 需要经 AssetManager 读取，
 * 原生 ZipInputStream 解 12MB/590 条目只占几十毫秒，不必把整包搬进 Dart 堆。
 *
 * 安全边界（与 installer/packkit/resources.py 的取齐）：
 * - 拒绝绝对路径与 `..` 穿越条目（坏包不能写出目标目录）；
 * - 单条目 64MB、总量 512MB、条目数 4096 三重上限，防异常包吃爆设备；
 * - 先解到 `<dest>.tmp`，全部成功后才替换正式目录，半包不会被当成完整资源。
 *
 * 调用方是 Dart 侧 `lib/core/io/resource_unpacker.dart`；解包完成后由 Dart
 * 侧校验目录结构并写 `builtin_dirs.json` 与版本戳，原生侧不判定业务完整性。
 */
object ResourceBridge {
    private const val TAG = "AuraResource"

    private const val MAX_ENTRIES = 4096
    private const val MAX_ENTRY_BYTES = 64L * 1024 * 1024
    private const val MAX_TOTAL_BYTES = 512L * 1024 * 1024

    /**
     * 解包 [assetPaths]（APK 内相对 assets 根的路径，如
     * `resources/auradsp-resource-core.zip`；zip 位于
     * `app/src/main/assets/resources/`，由 AGP 打包，不经 Flutter 资产）
     * 到 [destRoot]。
     *
     * @return 实际写出的文件条目数（不含目录条目）。
     */
    @Throws(Exception::class)
    fun unpack(context: Context, assetPaths: List<String>, destRoot: String): Int {
        if (assetPaths.isEmpty()) throw IllegalArgumentException("no asset packs")
        val dest = File(destRoot)
        val parent = dest.parentFile ?: throw IllegalArgumentException("bad dest: $destRoot")
        parent.mkdirs()
        val tmp = File(parent, dest.name + ".tmp")
        if (tmp.exists() && !tmp.deleteRecursively()) {
            throw IllegalStateException("cannot clear temp dir: ${tmp.absolutePath}")
        }
        if (!tmp.mkdirs() && !tmp.isDirectory) {
            throw IllegalStateException("cannot create temp dir: ${tmp.absolutePath}")
        }

        var written = 0
        var totalBytes = 0L
        try {
            for (assetPath in assetPaths) {
                context.assets.open(assetPath).use { raw ->
                    ZipInputStream(raw.buffered()).use { zip ->
                        while (true) {
                            val entry = zip.nextEntry ?: break
                            val name = entry.name
                            if (name.isNullOrBlank()) {
                                zip.closeEntry()
                                continue
                            }
                            if (name.startsWith("/") || name.contains("..")) {
                                throw SecurityException("unsafe zip entry: $name")
                            }
                            val outFile = File(tmp, name)
                            // 双保险：解出来的真实路径必须在 tmp 之内
                            if (!outFile.canonicalPath.startsWith(tmp.canonicalPath + File.separator) &&
                                outFile.canonicalPath != tmp.canonicalPath
                            ) {
                                throw SecurityException("zip entry escapes dest: $name")
                            }
                            if (entry.isDirectory) {
                                outFile.mkdirs()
                                zip.closeEntry()
                                continue
                            }
                            if (written >= MAX_ENTRIES) {
                                throw IllegalStateException("too many entries: $written")
                            }
                            outFile.parentFile?.mkdirs()
                            var entryBytes = 0L
                            FileOutputStream(outFile).use { out ->
                                val buf = ByteArray(64 * 1024)
                                while (true) {
                                    val n = zip.read(buf)
                                    if (n <= 0) break
                                    entryBytes += n
                                    totalBytes += n
                                    if (entryBytes > MAX_ENTRY_BYTES) {
                                        throw IllegalStateException("entry too large: $name")
                                    }
                                    if (totalBytes > MAX_TOTAL_BYTES) {
                                        throw IllegalStateException("archive too large")
                                    }
                                    out.write(buf, 0, n)
                                }
                            }
                            written++
                            zip.closeEntry()
                        }
                    }
                }
            }

            // 全部成功才替换正式目录
            if (dest.exists() && !dest.deleteRecursively()) {
                throw IllegalStateException("cannot clear dest: ${dest.absolutePath}")
            }
            if (!tmp.renameTo(dest)) {
                throw IllegalStateException("cannot promote temp dir to ${dest.absolutePath}")
            }
            Log.i(TAG, "unpacked $written files into ${dest.absolutePath}")
            return written
        } catch (e: Exception) {
            tmp.deleteRecursively()
            Log.e(TAG, "unpack failed", e)
            throw e
        }
    }
}
