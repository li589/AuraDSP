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
 *
 * 已完结代际（2026-12-12）：`markFinished` 即使当时还没被 `markStuck`
 * 也记下来，`markStuck` 见到该代际已完结就忽略。否则存在这样的窗口：
 * 调用方采样到 `isAlive==true` → 泵在此期间正常退出并 `markFinished`
 * （此时 stuckGeneration 还是 0，什么也没清）→ 调用方随后 `markStuck`，
 * 记录下一个**已经死掉**的代际，`canStart()` 永久 false，之后每次捕获
 * 都判 pump_stuck。两个调用仍须在同一把锁内。
 */
internal class PumpGate {
    private var stuckGeneration = 0
    /** 最近一次 markFinished 的代际；0 表示还没有泵正常收尾过。 */
    private var finishedGeneration = 0

    fun markStuck(generation: Int) {
        // 该代际已经正常收尾了：不要把它记成僵尸
        if (finishedGeneration == generation) return
        stuckGeneration = generation
    }

    fun markFinished(generation: Int) {
        finishedGeneration = generation
        if (stuckGeneration == generation) stuckGeneration = 0
    }

    fun canStart(): Boolean = stuckGeneration == 0
}
