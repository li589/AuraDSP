package com.auradsp.app

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 2026-12-12 审查 AND 分区修复的纯逻辑回归（AND-04/18/25/26）。 */
class AndroidFixLogicTest {

    @Test
    fun paramGuardRejectsOversizeAndNulNames() {
        assertTrue(ParamGuard.nameOk("channels.mode"))
        assertFalse(ParamGuard.nameOk(""))
        assertFalse(ParamGuard.nameOk("x".repeat(256)))
        assertFalse(ParamGuard.nameOk("channels.mode\u0000junk"))
        assertTrue(ParamGuard.capacityOk(4))
        assertFalse(ParamGuard.capacityOk(0))
        assertFalse(ParamGuard.capacityOk(ParamGuard.MAX_VALUE_BYTES + 1))
        assertFalse(ParamGuard.valueOk(ByteArray(ParamGuard.MAX_VALUE_BYTES + 1)))
    }

    @Test
    fun boundedParamCacheEvictsEldestAndRejectsOversize() {
        val cache = BoundedParamCache(maxEntries = 2, maxBytes = 10)
        assertTrue(cache.put("a", ByteArray(4)))
        assertTrue(cache.put("b", ByteArray(4)))
        assertTrue(cache.put("c", ByteArray(4)))
        assertEquals(listOf("b", "c"), cache.snapshot().map { it.first })
        // 同名更新不重复计数。
        assertTrue(cache.put("c", ByteArray(9)))
        assertEquals(listOf("c"), cache.snapshot().map { it.first })
        // 单条超上限拒绝且不清空既有缓存。
        assertFalse(cache.put("huge", ByteArray(11)))
        assertEquals(listOf("c"), cache.snapshot().map { it.first })
    }

    @Test
    fun pumpGateBlocksRestartUntilStuckPumpFinishes() {
        val gate = PumpGate()
        assertTrue(gate.canStart())
        gate.markStuck(3)
        assertFalse(gate.canStart())
        gate.markFinished(2) // 别的代际退出不放行
        assertFalse(gate.canStart())
        gate.markFinished(3)
        assertTrue(gate.canStart())
    }

    @Test
    fun systemFxSanitizeDropsNonFiniteAndDuplicateFreqs() {
        val nodes = SystemFxSanitize.cleanNodes(
            listOf(1000.0, 100.0, 100.0, Double.NaN, -50.0, 200.0),
            listOf(1.0, 2.0, 3.0, 4.0, 5.0, Double.POSITIVE_INFINITY),
        )
        assertEquals(listOf(100.0 to 2.0, 1000.0 to 1.0), nodes)
        assertEquals(0.0, SystemFxSanitize.finiteOr(Double.NaN, 0.0), 0.0)
        assertEquals(120.0, SystemFxSanitize.bassCutoffOr(-5.0), 0.0)
        assertEquals(120.0, SystemFxSanitize.bassCutoffOr(Double.NaN), 0.0)
    }

    @Test
    fun resourcePromoteKeepsOldDirWhenRenameFails() {
        val root = Files.createTempDirectory("auradsp-promote").toFile()
        try {
            val dest = File(root, "res").apply { mkdirs() }
            File(dest, "old.txt").writeText("old")
            val tmp = File(root, "res.tmp").apply { mkdirs() }
            File(tmp, "new.txt").writeText("new")
            assertTrue(ResourceBridge.promoteDir(tmp, dest))
            assertEquals("new", File(dest, "new.txt").readText())
            assertFalse(File(dest, "old.txt").exists())
            assertFalse(tmp.exists())
            // tmp 不存在（推广源丢失）时旧目录必须原样保留。
            assertFalse(ResourceBridge.promoteDir(File(root, "missing"), dest))
            assertEquals("new", File(dest, "new.txt").readText())
        } finally {
            root.deleteRecursively()
        }
    }
}
