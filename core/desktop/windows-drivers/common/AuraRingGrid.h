/*++

Module Name:

    AuraRingGrid.h

Abstract:

    渲染共享环溢出修剪的帧格保持。纯函数、无 CRT、无分配，内核
    （ControlDevice.cpp 的 AuraControlDevice_WriteRenderSamples）与宿主
    门禁（smoke_vaio_clock_grid.py）编译共用同一实现。

    背景（白噪声专项 S3 / DRV-TASK-02 待闭环项 1，2026-12-13）：

      单次写入超过环容量时只保留最近一圈。旧实现直接丢弃
      (ByteCount - DataSize) 字节——调用方已贴帧、环数据区又是 288 的
      倍数时，这个丢弃量恰好是帧倍数；但那是两条外部前提推出来的，
      写入点自己并不保证。任何一条被打破（运行中换格式后缓冲不再是
      现行帧格的倍数、将来的调用方传入非帧倍数长度），环字节流就相对
      帧格被旋转，int16 采样此后一直被读成字节序错位（实测指纹
      ac1 -0.528）。VirtualClock 的帧量化与 AdvanceAndCopyLocked 的
      贴帧只覆盖停滞钳制那一处丢弃，管不到这里。

      本函数把丢弃量向上取整到帧倍数：保留段的起点落在数据自身的
      帧边界上，保留长度比一圈短至多 BlockAlign-1 字节。丢弃量本就是
      帧倍数时，结果与旧实现逐字节相同。

      BlockAlign 0 / 1 不做取整（即旧实现行为）。

--*/

#ifndef _AURA_RING_GRID_H_
#define _AURA_RING_GRID_H_

// 返回本次写入应丢弃的头部字节数（0 = 不溢出，整段保留）。
//   丢弃量 <= ByteCount；
//   ByteCount - 丢弃量 <= DataSize（保留段装得进环）；
//   BlockAlign > 1 时丢弃量恒为 BlockAlign 的倍数——仅 DataSize <
//   BlockAlign 的退化几何例外（环装不下一帧，整段丢弃）。
static unsigned long
AuraRingGridOverflowDrop(
    unsigned long ByteCount,
    unsigned long DataSize,
    unsigned long BlockAlign
    )
{
    unsigned long long drop;

    if (DataSize == 0 || ByteCount <= DataSize)
    {
        return 0;
    }
    drop = (unsigned long long)ByteCount - DataSize;
    if (BlockAlign > 1)
    {
        drop += BlockAlign - 1;
        drop -= drop % BlockAlign;
    }
    // 只有 DataSize < BlockAlign 的退化几何才可能取整到整段之外：
    // 此时环装不下一帧，丢弃量取 ByteCount（整段丢光，不下溢）。
    if (drop >= (unsigned long long)ByteCount)
    {
        return ByteCount;
    }
    return (unsigned long)drop;
}

#endif // _AURA_RING_GRID_H_
