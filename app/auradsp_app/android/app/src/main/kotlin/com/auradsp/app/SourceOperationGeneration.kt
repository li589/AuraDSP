package com.auradsp.app

/**
 * 测试音源的源操作代际。
 *
 * 仅在 TestSourcePlayer 的状态锁内推进和读取。startFile/startTone/stop 等
 * “更换或卸载播放源”的操作取新令牌；pause/resume/seek/updateTone 不换源，
 * 因而不推进。迟到的异步准备结果只能释放自己的临时播放器，不能替换或停止
 * 令牌更新的播放源。
 */
internal class SourceOperationGeneration {
    private var value = 0L

    fun next(): Long {
        check(value < Long.MAX_VALUE) { "source operation generation exhausted" }
        value++
        return value
    }

    fun isCurrent(token: Long): Boolean = token == value
}
