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

/**
 * 捕获泵的僵尸代际闸门（AND-04）。
 *
 * stop 时 join 超时意味着旧泵可能仍在 nativeProcess 里摸 Dart 的裸
 * handle；此时绝不允许新一轮捕获与它并发（同一 handle 双泵）。闸门
 * 记住卡住的代际，旧泵真正退出（finally）后才放行新启动。
 * 调用方负责同步（服务侧在 releaseLock 内调用）。
 */
internal class PumpGate {
    private var stuckGeneration = 0

    fun markStuck(generation: Int) {
        stuckGeneration = generation
    }

    fun markFinished(generation: Int) {
        if (stuckGeneration == generation) stuckGeneration = 0
    }

    fun canStart(): Boolean = stuckGeneration == 0
}
