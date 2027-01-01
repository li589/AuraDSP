// channel_map_test.cpp — engine/chain/channel_map.h 数值单测。
//
// 第五十五轮：声道适配统一表的回归守卫（位置映射、离散
// gather/scatter、矩阵下混全表）。重点哨：8→4 折叠主次——
// BL/BR 必须原量、SL/SR 乘 k 折入（r47 定案、r55 在 VAIO
// 侧纠偏后由本表统一）。标记值 = 下标+1，折叠项按 k 加权，
// 浮点比较容差 1e-6。由 smoke_channel_map.py 驱动。
#include <cmath>
#include <cstdio>

#include "chain/channel_map.h"

static int g_fail = 0;

static void Check(const char* name, bool ok) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++g_fail;
}

static bool Near(float a, float b) { return std::fabs(a - b) < 1e-6f; }

static bool FrameNear(const float* got, const float* want, int n) {
    for (int i = 0; i < n; ++i) {
        if (!Near(got[i], want[i])) return false;
    }
    return true;
}

int main() {
    const float k = kChmapFoldK;

    // ---- 位置表 ----
    Check("pos eng4/strm8 rear -> 6,7",
          chmap_stream_pos(4, 8, 2) == 6 && chmap_stream_pos(4, 8, 3) == 7);
    Check("pos eng4/strm6 rear -> 4,5",
          chmap_stream_pos(4, 6, 2) == 4 && chmap_stream_pos(4, 6, 3) == 5);
    Check("pos eng4 front identity",
          chmap_stream_pos(4, 8, 0) == 0 && chmap_stream_pos(4, 8, 1) == 1);
    Check("pos eng6/strm8 identity",
          chmap_stream_pos(6, 8, 4) == 4 && chmap_stream_pos(6, 8, 5) == 5);
    Check("pos eng2/strm8 identity",
          chmap_stream_pos(2, 8, 0) == 0 && chmap_stream_pos(2, 8, 1) == 1);
    Check("pos eng8 identity",
          chmap_stream_pos(8, 8, 6) == 6 && chmap_stream_pos(8, 8, 7) == 7);
    Check("pos eng8/strm4 drops side pair (no collision with BL/BR)",
          chmap_stream_pos(8, 4, 4) == -1 &&
          chmap_stream_pos(8, 4, 5) == -1 &&
          chmap_stream_pos(8, 4, 6) == 2 &&
          chmap_stream_pos(8, 4, 7) == 3);
    Check("pos eng8/strm5 keeps side pair, drops back pair",
          chmap_stream_pos(8, 5, 4) == 3 &&
          chmap_stream_pos(8, 5, 5) == 4 &&
          chmap_stream_pos(8, 5, 6) == -1 &&
          chmap_stream_pos(8, 5, 7) == -1);
    Check("pos eng8/strm7 keeps side pair, drops back pair",
          chmap_stream_pos(8, 7, 4) == 4 &&
          chmap_stream_pos(8, 7, 5) == 5 &&
          chmap_stream_pos(8, 7, 6) == -1 &&
          chmap_stream_pos(8, 7, 7) == -1);

    // ---- 离散 gather/scatter ----
    {
        const float s8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        float d[8] = {};
        chmap_gather_discrete(s8, 8, d, 4, 1);
        const float want[4] = {1, 2, 7, 8};
        Check("gather 8->4 takes ch 1,2,7,8", FrameNear(d, want, 4));
        chmap_gather_discrete(s8, 8, d, 6, 1);
        const float want6[6] = {1, 2, 3, 4, 5, 6};
        Check("gather 8->6 takes first six", FrameNear(d, want6, 6));
    }
    {
        const float s6[6] = {1, 2, 3, 4, 5, 6};
        float d[4] = {};
        chmap_gather_discrete(s6, 6, d, 4, 1);
        const float want[4] = {1, 2, 5, 6};
        Check("gather 6->4 takes ch 1,2,5,6", FrameNear(d, want, 4));
    }
    {
        const float e4[4] = {10, 20, 30, 40};
        float d[8];
        for (float& v : d) v = 99.0f;
        chmap_scatter_discrete(e4, 4, d, 8, 1);
        const float want[8] = {10, 20, 0, 0, 0, 0, 30, 40};
        Check("scatter 4->8 writes pos 1,2,7,8 only", FrameNear(d, want, 8));
        float d6[6];
        for (float& v : d6) v = 99.0f;
        chmap_scatter_discrete(e4, 4, d6, 6, 1);
        const float want6[6] = {10, 20, 0, 0, 30, 40};
        Check("scatter 4->6 writes pos 1,2,5,6 only", FrameNear(d6, want6, 6));
    }
    {
        const float e8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        float d4[4] = {};
        chmap_scatter_discrete(e8, 8, d4, 4, 1);
        const float want4[4] = {1, 2, 7, 8};
        Check("scatter 8->4 keeps BL/BR, drops SL/SR without overwrite",
              FrameNear(d4, want4, 4));
        float d5[5] = {};
        chmap_scatter_discrete(e8, 8, d5, 5, 1);
        const float want5[5] = {1, 2, 3, 5, 6};
        Check("scatter 8->5 drops BL/BR, keeps SL/SR",
              FrameNear(d5, want5, 5));
        float d7[7] = {};
        chmap_scatter_discrete(e8, 8, d7, 7, 1);
        const float want7[7] = {1, 2, 3, 4, 5, 6, 0};
        Check("scatter 8->7 drops BL/BR, keeps SL/SR/BC",
              FrameNear(d7, want7, 7));
    }

    // ---- 矩阵下混 ----
    {
        const float s8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        float d[8] = {};
        chmap_fold_frame(s8, 8, d, 6);
        const float w6[6] = {1, 2, 3, 4, 5 + 7 * k, 6 + 8 * k};
        Check("fold 8->6: BL/BR fold into SL/SR", FrameNear(d, w6, 6));
        chmap_fold_frame(s8, 8, d, 4);
        const float w4[4] = {1 + 3 * k, 2 + 3 * k, 7 + 5 * k, 8 + 6 * k};
        Check("fold 8->4: BL/BR primary, SL/SR folded", FrameNear(d, w4, 4));
        chmap_fold_frame(s8, 8, d, 2);
        const float w2[2] = {1 + (3 + 5 + 7) * k, 2 + (3 + 6 + 8) * k};
        Check("fold 8->2: all but LFE fold", FrameNear(d, w2, 2));
    }
    {
        const float s6[6] = {1, 2, 3, 4, 5, 6};
        float d[6] = {};
        chmap_fold_frame(s6, 6, d, 4);
        const float w4[4] = {1 + 3 * k, 2 + 3 * k, 5, 6};
        Check("fold 6->4: SL/SR land on BL/BR at unity", FrameNear(d, w4, 4));
        chmap_fold_frame(s6, 6, d, 2);
        const float w2[2] = {1 + (3 + 5) * k, 2 + (3 + 6) * k};
        Check("fold 6->2", FrameNear(d, w2, 2));
    }
    {
        const float s4[4] = {1, 2, 3, 4};
        float d[4] = {};
        chmap_fold_frame(s4, 4, d, 2);
        const float w2[2] = {1 + 3 * k, 2 + 4 * k};
        Check("fold 4->2: BL/BR fold into L/R", FrameNear(d, w2, 2));
        chmap_fold_frame(s4, 4, d, 4);
        Check("fold 4->4 is copy", FrameNear(d, s4, 4));
    }
    {
        const float s3[3] = {1, 2, 3};
        float d[2] = {};
        chmap_fold_frame(s3, 3, d, 2);
        const float w3[2] = {1 + 3 * k, 2 + 3 * k};
        Check("fold 3->2: C folds", FrameNear(d, w3, 2));
        const float s5[5] = {1, 2, 3, 4, 5};
        chmap_fold_frame(s5, 5, d, 2);
        const float w5[2] = {1 + (3 + 4) * k, 2 + (3 + 5) * k};
        Check("fold 5->2: C/SL/SR fold, no LFE", FrameNear(d, w5, 2));
    }
    {
        // 多帧交织 fold（chmap_fold 帧循环）
        const float s[16] = {1, 2, 3, 4, 5, 6, 7, 8,
                             8, 7, 6, 5, 4, 3, 2, 1};
        float d[8] = {};
        chmap_fold(s, 8, d, 4, 2);
        const float w[8] = {1 + 3 * k, 2 + 3 * k, 7 + 5 * k, 8 + 6 * k,
                            8 + 6 * k, 7 + 6 * k, 2 + 4 * k, 1 + 3 * k};
        Check("fold 8->4 x2 frames interleaved", FrameNear(d, w, 8));
    }

    // ---- Windows 掩码规范化与映射（WIN-20／WIN-56）----
    Check("mask canonical 2/4/6/8",
          chmap_mask_canonical(2) == 0x3 &&
          chmap_mask_canonical(4) == 0x33 &&
          chmap_mask_canonical(6) == 0x60F &&
          chmap_mask_canonical(8) == 0x63F);
    Check("mask normalize accepts 5.1 back/side and 7.1 wide/surround",
          chmap_mask_normalize(6, 0x3F) == 0x3F &&
          chmap_mask_normalize(6, 0x60F) == 0x60F &&
          chmap_mask_normalize(8, 0xFF) == 0xFF &&
          chmap_mask_normalize(8, 0x63F) == 0x63F);
    Check("mask normalize rejects 3.1/unknown/wrong width",
          chmap_mask_normalize(4, 0x0F) == 0 &&
          chmap_mask_normalize(6, 0x33) == 0 &&
          chmap_mask_normalize(8, 0x3F) == 0 &&
          chmap_mask_normalize(6, 0x800) == 0);
    Check("mask normalize zero falls back to canonical",
          chmap_mask_normalize(6, 0) == 0x60F &&
          chmap_mask_normalize(8, 0) == 0x63F);

    {
        int map[8] = {};
        Check("mask map 5.1 back/side identity positions",
              chmap_mask_win_to_eng(6, 0x3F, map) &&
              map[0] == 0 && map[1] == 1 && map[2] == 2 &&
              map[3] == 3 && map[4] == 4 && map[5] == 5 &&
              chmap_mask_win_to_eng(6, 0x60F, map) &&
              map[4] == 4 && map[5] == 5);
        Check("mask map 7.1 surround is identity; wide swaps SL/SR into wide slots",
              chmap_mask_win_to_eng(8, 0x63F, map) &&
              map[0] == 0 && map[1] == 1 && map[2] == 2 &&
              map[3] == 3 && map[4] == 4 && map[5] == 5 &&
              map[6] == 6 && map[7] == 7 &&
              chmap_mask_win_to_eng(8, 0xFF, map) &&
              map[4] == 6 && map[5] == 7 && map[6] == 4 && map[7] == 5);
        Check("mask map 7ch moves BC after SL/SR",
              chmap_mask_win_to_eng(7, 0x70F, map) &&
              map[0] == 0 && map[1] == 1 && map[2] == 2 &&
              map[3] == 3 && map[4] == 6 && map[5] == 4 &&
              map[6] == 5);
    }

    {
        const float s8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        float d[8] = {};
        chmap_mask_remap_frame(s8, 8, d, 8, 0x63F);
        const float w63f[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        Check("mask remap 8->8 7.1 surround identity", FrameNear(d, w63f, 8));
        chmap_mask_remap_frame(s8, 8, d, 8, 0xFF);
        const float wff[8] = {1, 2, 3, 4, 7, 8, 5, 6};
        Check("mask remap 8->8 7.1 wide order", FrameNear(d, wff, 8));
        chmap_mask_remap_frame(s8, 8, d, 6, 0x3F);
        const float w86b[6] = {1, 2, 3, 4, 5 + 7 * k, 6 + 8 * k};
        Check("mask remap 8->6 5.1 back", FrameNear(d, w86b, 6));
        chmap_mask_remap_frame(s8, 8, d, 6, 0x60F);
        Check("mask remap 8->6 5.1 side", FrameNear(d, w86b, 6));
        chmap_mask_remap_frame(s8, 8, d, 5, 0x607);
        const float w85[5] = {1, 2, 3, 5 + 7 * k, 6 + 8 * k};
        Check("mask remap 8->5 odd width", FrameNear(d, w85, 5));
        chmap_mask_remap_frame(s8, 8, d, 7, 0x70F);
        const float w87[7] = {1, 2, 3, 4, (7 + 8) * k, 5, 6};
        Check("mask remap 8->7 odd width", FrameNear(d, w87, 7));
        const float s4[4] = {1, 2, 3, 4};
        chmap_mask_remap_frame(s4, 4, d, 6, 0x3F);
        const float w46b[6] = {1, 2, 0, 0, 3, 4};
        Check("mask remap 4->6 5.1 back", FrameNear(d, w46b, 6));
        chmap_mask_remap_frame(s4, 4, d, 5, 0x607);
        const float w45[5] = {1, 2, 0, 3, 4};
        Check("mask remap 4->5 odd width", FrameNear(d, w45, 5));
        chmap_mask_remap_frame(s4, 4, d, 7, 0x70F);
        const float w47[7] = {1, 2, 0, 0, 0, 3, 4};
        Check("mask remap 4->7 odd width", FrameNear(d, w47, 7));
        const float s3[3] = {1, 2, 3};
        chmap_mask_remap_frame(s3, 3, d, 4, 0x33);
        const float w34[4] = {1 + 3 * k, 2 + 3 * k, 0, 0};
        Check("mask remap 3->4 folds C", FrameNear(d, w34, 4));
        const float s5[5] = {1, 2, 3, 4, 5};
        chmap_mask_remap_frame(s5, 5, d, 4, 0x33);
        const float w54[4] = {1 + 3 * k, 2 + 3 * k, 4, 5};
        Check("mask remap 5->4 odd width", FrameNear(d, w54, 4));
        const float s7[7] = {1, 2, 3, 4, 5, 6, 7};
        chmap_mask_remap_frame(s7, 7, d, 6, 0x60F);
        const float w76[6] = {1, 2, 3, 4, 5 + 7 * k, 6 + 7 * k};
        Check("mask remap 7->6 odd width", FrameNear(d, w76, 6));
        chmap_mask_remap_frame(s7, 7, d, 8, 0x63F);
        const float w78[8] = {1, 2, 3, 4, 5, 6, 7 * k, 7 * k};
        Check("mask remap 7->8 odd width", FrameNear(d, w78, 8));
        chmap_mask_remap_frame(s4, 4, d, 4, 0x0F);
        const float w4fallback[4] = {1 + 3 * k, 2 + 4 * k, 0, 0};
        Check("mask remap unsupported 3.1 falls back stereo",
              FrameNear(d, w4fallback, 4));
    }

    {
        float p[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        chmap_mask_permute_to_engine(p, 8, 0x63F, 1);
        const float w[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        Check("mask permute 7.1 surround is identity", FrameNear(p, w, 8));
        float p2[8] = {1, 2, 3, 4, 7, 8, 5, 6};
        chmap_mask_permute_to_engine(p2, 8, 0xFF, 1);
        Check("mask permute 7.1 wide -> engine order", FrameNear(p2, w, 8));
    }

    // ---- 奇宽与 4→5/7、8→5/7 显式折叠 ----
    {
        const float s4[4] = {1, 2, 3, 4};
        float d[8] = {};
        chmap_fold_frame(s4, 4, d, 5);
        const float w45[5] = {1, 2, 0, 3, 4};
        Check("fold 4->5: BL/BR land on SL/SR", FrameNear(d, w45, 5));
        chmap_fold_frame(s4, 4, d, 7);
        const float w47[7] = {1, 2, 0, 0, 3, 4, 0};
        Check("fold 4->7: BL/BR land on SL/SR", FrameNear(d, w47, 7));
        const float s8[8] = {1, 2, 3, 4, 5, 6, 7, 8};
        chmap_fold_frame(s8, 8, d, 5);
        const float w85[5] = {1, 2, 3, 5 + 7 * k, 6 + 8 * k};
        Check("fold 8->5: BL/BR fold into SL/SR", FrameNear(d, w85, 5));
        chmap_fold_frame(s8, 8, d, 7);
        const float w87[7] = {1, 2, 3, 4, 5, 6, (7 + 8) * k};
        Check("fold 8->7: BL/BR fold into BC", FrameNear(d, w87, 7));
        const float s5[5] = {1, 2, 3, 4, 5};
        chmap_fold_frame(s5, 5, d, 7);
        const float w57[7] = {1, 2, 3, 0, 4, 5, 0};
        Check("fold 5->7: SL/SR shift to engine slots", FrameNear(d, w57, 7));
        const float s7[7] = {1, 2, 3, 4, 5, 6, 7};
        chmap_fold_frame(s7, 7, d, 8);
        const float w78[8] = {1, 2, 3, 4, 5, 6, 7 * k, 7 * k};
        Check("fold 7->8: BC folds into BL/BR", FrameNear(d, w78, 8));
        const float s3[3] = {1, 2, 3};
        chmap_fold_frame(s3, 3, d, 4);
        const float w34[4] = {1 + 3 * k, 2 + 3 * k, 0, 0};
        Check("fold 3->4: C folds into FL/FR", FrameNear(d, w34, 4));
        chmap_fold_frame(s5, 5, d, 4);
        const float w54[4] = {1 + 3 * k, 2 + 3 * k, 4, 5};
        Check("fold 5->4: SL/SR land on BL/BR", FrameNear(d, w54, 4));
        chmap_fold_frame(s7, 7, d, 6);
        const float w76[6] = {1, 2, 3, 4, 5 + 7 * k, 6 + 7 * k};
        Check("fold 7->6: BC folds into SL/SR", FrameNear(d, w76, 6));
        chmap_fold_frame(s7, 7, d, 5);
        const float w75[5] = {1, 2, 3, 5 + 7 * k, 6 + 7 * k};
        Check("fold 7->5: BC folds into SL/SR", FrameNear(d, w75, 5));
        chmap_fold_frame(s8, 8, d, 3);
        const float w83[3] = {1 + (5 + 7) * k, 2 + (6 + 8) * k, 3};
        Check("fold 8->3: surrounds fold into FL/FR", FrameNear(d, w83, 3));
    }
    Check("stream pos 4->5/7 and 5->7 odd widths",
          chmap_stream_pos(4, 5, 2) == 3 && chmap_stream_pos(4, 5, 3) == 4 &&
          chmap_stream_pos(4, 7, 2) == 4 && chmap_stream_pos(4, 7, 3) == 5 &&
          chmap_stream_pos(5, 7, 3) == 4 && chmap_stream_pos(5, 7, 4) == 5);
    Check("stream pos drops unmatched odd channels",
          chmap_stream_pos(7, 8, 6) == -1 &&
          chmap_stream_pos(3, 4, 2) == -1);

    std::printf(g_fail == 0 ? "ALL PASS\n" : "FAILURES: %d\n", g_fail);
    return g_fail == 0 ? 0 : 1;
}
