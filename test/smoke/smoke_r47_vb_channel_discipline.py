#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_r47_vb_channel_discipline — 第四十七轮 S2 门禁。

定罪背景（r46 宾机实证 + 代码审计）：VB 泵 ProcessGroupVm 在
引擎处理前把非立体声道整组透传拷贝、scatter 只覆写 procCh
内的槽——设 5.1 时 BL/BR 原始直通，输出恒 7.1；且 gather 与
channels.mode 无关恒顺序截断，矩阵模式在引擎入口即与离散
同形（填充开关亦被透传掩盖）。本门禁钉住修复口径：

  1. PumpCtx 有 chanMode 影子，块快照与并行 cur* 发布齐备；
  2. 矩阵模式 gather 为折叠表（6/4/2 三档，系数同 APO 表）；
  3. 引擎生效路径 scatter 后未写槽一律清零（透传只属非处理
     路径）；
  4. 引擎生效路径 idle 判定的输出残量看全部 procCh 槽（WIN-48，2026-12-28）；
  5. VmBridge 两条参数路径（ApplyParamsString 实时 +
     SyncWorkChFromMirror 重建）只请求 pending 几何；workCh/chanMode
     由泵在完整 active geometry 匹配后统一发布。

2026-11-24 修订（审查 F-1 补登记后首跑）：折叠表已于第五十五轮
收编至 engine/chain/channel_map.h 单一真相，泵侧改逐帧委托
chmap_fold_frame——第 2 项的钉法由 r47 期泵内字面公式改为「泵
委托 + channel_map 表体口径（8→6 SL 主 BL 折、8→4 BL 主 SL 折、
折入 ×k、LFE 不入折）」，纪律本身不变。

2026-12-28 修订：channel_map 改为按扬声器身份折叠（WIN-20/56），
第 2 项改钉 speaker-identity 折叠与 LFE 丢弃；几何匹配表达式按
const bool matches 块取，避免换行漂移。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAILS = []


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def check(name, cond):
    print(("PASS " if cond else "FAIL ") + name)
    if not cond:
        FAILS.append(name)


def main():
    pump = read("core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h")
    bridge = read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp")

    check("PumpCtx chanMode shadow exists",
          "volatile LONG chanMode = 0;" in pump)
    check("block snapshot reads chanMode",
          "InterlockedCompareExchange(&c->chanMode, 0, 0)" in pump)
    check("parallel publish + worker snapshot carry chanMode",
          "c->curChanMode = chanMode;" in pump and
          "const long chanMode = c->curChanMode;" in pump)
    chmap = read("engine/chain/channel_map.h")
    fold = chmap.split("inline void chmap_fold_frame(", 1)[1].split(
        "inline void chmap_fold(", 1)[0]
    check("matrix fold gather for procCh 6/4",
          "chmap_fold_frame(b, 8, &sIn[i * procCh], procCh);" in pump
          and "const int spk = chmap_engine_speaker_at(srcCh, c);" in fold
          and "const int pos = chmap_engine_pos_of_speaker(dstCh, spk);" in fold
          and "const float f = srcHasBL ? k : 1.0f;" in fold
          and "out[spk == CHSPK_SL ? dstBL : dstBR] += v * f;" in fold
          and "out[spk == CHSPK_BL ? dstSL : dstSR] += v * k;" in fold)
    check("matrix fold gather for stereo (8->2, LFE excluded)",
          "chmap_fold_frame(b, 8, &sIn[i * 2], 2);" in pump
          and "case CHSPK_LFE:" in fold
          and "if (dstFL >= 0) out[dstFL] += v * k;" in fold
          and "if (dstFR >= 0) out[dstFR] += v * k;" in fold)
    check("engine path zeroes unwritten bus slots",
          "if (!written) {" in pump and
          "memset(dst, 0, (size_t)n * sizeof(float));" in pump)
    # WIN-48（2026-12-28）：idle 的输出残量看全部 procCh 槽。此前只看 FL/FR，
    # 主对静音而环绕有混响尾音时泵提前转 idle 把尾音切掉。
    check("engine path idle verdict scans every procCh output slot",
          "for (long i = 0; outSilent && i < n * procCh; ++i)" in pump and
          "if (sOut[i] != 0.0f) outSilent = false;" in pump and
          "oR != 0.0f) outSilent = false;" not in pump)
    check("bridge live path requests pending channels.mode geometry",
          'strcmp(id, "channels.mode") == 0' in bridge and
          "ApplyWorkGeometry(RequestedWorkChannels(), value)" in bridge and
          bridge.count("ApplyWorkGeometry(RequestedWorkChannels(), iv)") >= 2)
    check("bridge mirror sync restores pending chanMode geometry",
          'strcmp(g_mirror[i].id, "channels.mode") == 0' in bridge and
          "ApplyWorkGeometry(channels, mode == 1 ? 1 : 0)" in bridge)
    check("bridge does not bypass active geometry publication",
          "InterlockedExchange(&g_b.ctx.workCh" not in bridge and
          "InterlockedExchange(&g_b.ctx.chanMode" not in bridge)

    sync = pump.split("inline LONG SyncGeometryAtBlockStart(", 1)[1].split(
        "inline bool ProcessEngineGeometry(", 1)[0]
    guarded = sync.split("if (ready && haveGeometry)", 1)
    matches = sync.split("const bool matches", 1)[1].split(";", 1)[0]
    check("pump publishes workCh/chanMode only after full active match",
          len(guarded) == 2
          and "active.generation == requested" in matches
          and "active.channels == channels" in matches
          and "active.mode == mode" in matches
          and "InterlockedExchange(&c->workCh, common.channels)" in guarded[1]
          and "InterlockedExchange(&c->chanMode, common.mode)" in guarded[1])

    worker = pump.split("static DWORD WINAPI VmWorkerMain(", 1)[1].split(
        "inline void VmParallelShutdown(", 1)[0]
    claim = worker.find("InterlockedCompareExchange64(&c->workClaimPacked, next, cur)")
    process = worker.find("ProcessGroupVm(", claim)
    claimed_geometry = worker[claim:process]
    check("worker claim uses a generation-owned geometry snapshot",
          claim >= 0 and process > claim
          and "curExpectedGeometry[g]" not in claimed_geometry
          and "geometrySnapshots[" in claimed_geometry
          and "snapshot.generation" in claimed_geometry
          and "VmWorkComplete(c, gen, bit, snapshotIndex)" in worker)

    if FAILS:
        print("VB_CHANNEL_DISCIPLINE FAILURES:", FAILS)
        return 1
    print("vb_channel_discipline: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
