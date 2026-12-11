package com.auradsp.app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SourceOperationGenerationTest {
    @Test
    fun stalePrepareCannotClaimSourceAfterStopOrNewOperation() {
        val generation = SourceOperationGeneration()
        val fileToken = generation.next()
        assertTrue(generation.isCurrent(fileToken))

        // 主线程 stop/startTone 不经过 startFile 所在的 ioExecutor。
        val stopToken = generation.next()
        assertFalse(generation.isCurrent(fileToken))
        assertTrue(generation.isCurrent(stopToken))

        val toneToken = generation.next()
        assertFalse(generation.isCurrent(stopToken))
        assertFalse(generation.isCurrent(fileToken))
        assertTrue(generation.isCurrent(toneToken))
        assertNotEquals(fileToken, toneToken)
    }

    @Test
    fun repeatedSourceOperationsAdvanceMonotonically() {
        val generation = SourceOperationGeneration()
        val tokens = LongArray(128) { generation.next() }
        for (i in 1 until tokens.size) {
            assertTrue(tokens[i] > tokens[i - 1])
        }
        assertTrue(generation.isCurrent(tokens.last()))
        assertFalse(generation.isCurrent(tokens.first()))
    }
}
