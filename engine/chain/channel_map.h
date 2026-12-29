// channel_map.h — 流↔引擎声道适配的统一表（全平台单一真相）。
//
// 第五十五轮小量重构（user 裁定）：APO / VB / VAIO 三桥与 ASIO
// 驱动各自抄了一份声道位置映射与下混折叠表，历史上两次漂移
// （r47 修 APO/VB 时漏 VAIO 离散截断；r54 又发现 VAIO 矩阵
// 8→4 主次仍是旧表）。自本轮起表只存这一处，各宿主只留一行
// 委托；数值行为由 channel_map_test 宿主单测守。
//
// 声道序约定（与 speaker_layout.h 一致）：流序恒为标准序
// FL FR C LFE SL SR BL BR 的前 streamCh 位；引擎声道序按宽度
// 取布局——2=FL,FR；4=Quad（FL,FR,BL,BR）；6=FL,FR,C,LFE,SL,SR；
// 8=7.1 全序。故引擎 4ch 的 BL/BR 在 8 宽流里位于第 7/8 声道
// （下标 6/7）、在 6 宽流里位于第 5/6 声道（SL/SR 位）。
//
// 分层注记：引擎核心的 mx_downmix/mx_upmix（engine_chain.cpp）
// 是 DSP 链内部的立体声矩阵级（LFE 留存旁路、与上混回填成
// 对），与本头的「宿主适配」是两层，不在此合并。
#pragma once

#include <cstring>

#include "chain/channel_mask.h"
#include "chain/speaker_layout.h"

/* 折叠系数：标准 -3 dB（1/sqrt(2)）。 */
constexpr float kChmapFoldK = 0.70710678f;

/* 引擎声道 c 在 streamCh 宽的流中的位置（离散映射表）。
 * 按扬声器身份映射：4ch 的 BL/BR 在 6/8 宽流落到 SL/SR 或 BL/BR 槽；
 * 奇宽 3/5/7 按 layout_for 的 3.0/5.0/6.1 序显式映射（不再顺序截断）。
 * 无对应槽返回 -1（离散 gather/scatter 会丢弃/清零）。 */
inline int chmap_stream_pos(int engCh, int streamCh, int c) {
    if (engCh < 1 || engCh > 8 || streamCh < 1 || streamCh > 8 ||
        c < 0 || c >= engCh) {
        return -1;
    }
    const int spk = chmap_engine_speaker_at(engCh, c);
    if (spk == CHSPK_NONE) return -1;
    const int pos = chmap_engine_pos_of_speaker(streamCh, spk);
    if (pos >= 0) return pos;
    /* SL/SR ↔ BL/BR 回退只在引擎布局不含另一对时成立：8 宽引擎
     * 同时含两对，若仍回退，streamCh 缺一对（4/5/7 宽）时两对会
     * 撞到同一 stream 槽——gather 重复灌入、scatter 后写覆盖先写。 */
    if (spk == CHSPK_BL || spk == CHSPK_BR) {
        if (chmap_engine_pos_of_speaker(engCh, CHSPK_SL) >= 0 ||
            chmap_engine_pos_of_speaker(engCh, CHSPK_SR) >= 0) {
            return -1;
        }
        return chmap_engine_pos_of_speaker(
            streamCh, spk == CHSPK_BL ? CHSPK_SL : CHSPK_SR);
    }
    if (spk == CHSPK_SL || spk == CHSPK_SR) {
        if (chmap_engine_pos_of_speaker(engCh, CHSPK_BL) >= 0 ||
            chmap_engine_pos_of_speaker(engCh, CHSPK_BR) >= 0) {
            return -1;
        }
        return chmap_engine_pos_of_speaker(
            streamCh, spk == CHSPK_SL ? CHSPK_BL : CHSPK_BR);
    }
    return -1;
}

/* 矩阵下混一帧：srcCh 宽流帧 → dstCh 宽（任意宽度，含奇宽）。
 * 按扬声器身份放置；目标没有的声道按角色折叠：
 *   - LFE 无处可去时丢弃；
 *   - C 折入 FL/FR（×k）；
 *   - SL/SR 优先落 BL/BR（源同时有 BL/BR 时 ×k，否则原量），
 *     否则折入 FL/FR（×k）；
 *   - BL/BR 优先落 BC（×k），否则落 SL/SR（源同时有 SL/SR 时 ×k，
 *     否则原量），否则折入 FL/FR（×k）；
 *   - BC 落 BL/BR 或 SL/SR（各 ×k），否则折入 FL/FR（×k）。
 * 8→4 仍保持 BL/BR 为主、SL/SR 折入；6→4 的 SL/SR 原量落 BL/BR；
 * 8→6 的 BL/BR 折入 SL/SR；8→7 的 BL/BR 折入 BC；4→5/7 的 BL/BR
 * 原量落 SL/SR；奇宽不再走顺序截断。 */
inline void chmap_fold_frame(const float* in, int srcCh,
                             float* out, int dstCh) {
    if (srcCh <= 0 || dstCh <= 0 || srcCh > 8 || dstCh > 8) return;
    for (int c = 0; c < dstCh; ++c) out[c] = 0.0f;
    const float k = kChmapFoldK;
    const bool srcHasSL = chmap_engine_pos_of_speaker(srcCh, CHSPK_SL) >= 0;
    const bool srcHasBL = chmap_engine_pos_of_speaker(srcCh, CHSPK_BL) >= 0;
    const int dstFL = chmap_engine_pos_of_speaker(dstCh, CHSPK_FL);
    const int dstFR = chmap_engine_pos_of_speaker(dstCh, CHSPK_FR);
    const int dstSL = chmap_engine_pos_of_speaker(dstCh, CHSPK_SL);
    const int dstSR = chmap_engine_pos_of_speaker(dstCh, CHSPK_SR);
    const int dstBL = chmap_engine_pos_of_speaker(dstCh, CHSPK_BL);
    const int dstBR = chmap_engine_pos_of_speaker(dstCh, CHSPK_BR);
    const int dstBC = chmap_engine_pos_of_speaker(dstCh, CHSPK_BC);
    for (int c = 0; c < srcCh; ++c) {
        const int spk = chmap_engine_speaker_at(srcCh, c);
        if (spk == CHSPK_NONE) continue;
        const float v = in[c];
        const int pos = chmap_engine_pos_of_speaker(dstCh, spk);
        if (pos >= 0) {
            out[pos] += v;
            continue;
        }
        switch (spk) {
            case CHSPK_LFE:
                break;
            case CHSPK_C:
                if (dstFL >= 0) out[dstFL] += v * k;
                if (dstFR >= 0) out[dstFR] += v * k;
                break;
            case CHSPK_SL:
            case CHSPK_SR:
                if (dstBL >= 0 && dstBR >= 0) {
                    const float f = srcHasBL ? k : 1.0f;
                    out[spk == CHSPK_SL ? dstBL : dstBR] += v * f;
                } else if (spk == CHSPK_SL) {
                    if (dstFL >= 0) out[dstFL] += v * k;
                } else {
                    if (dstFR >= 0) out[dstFR] += v * k;
                }
                break;
            case CHSPK_BL:
            case CHSPK_BR:
                if (dstSL >= 0 && dstSR >= 0) {
                    if (srcHasSL) {
                        if (dstBC >= 0) {
                            out[dstBC] += v * k;
                        } else {
                            out[spk == CHSPK_BL ? dstSL : dstSR] += v * k;
                        }
                    } else {
                        out[spk == CHSPK_BL ? dstSL : dstSR] += v;
                    }
                } else if (dstBC >= 0) {
                    out[dstBC] += v * k;
                } else if (spk == CHSPK_BL) {
                    if (dstFL >= 0) out[dstFL] += v * k;
                } else {
                    if (dstFR >= 0) out[dstFR] += v * k;
                }
                break;
            case CHSPK_BC:
                if (dstBL >= 0 && dstBR >= 0) {
                    out[dstBL] += v * k;
                    out[dstBR] += v * k;
                } else if (dstSL >= 0 && dstSR >= 0) {
                    out[dstSL] += v * k;
                    out[dstSR] += v * k;
                } else {
                    if (dstFL >= 0) out[dstFL] += v * k;
                    if (dstFR >= 0) out[dstFR] += v * k;
                }
                break;
            default:
                break;
        }
    }
}

/* 矩阵下混（交织多帧）：逐帧 chmap_fold_frame。 */
inline void chmap_fold(const float* src, int srcCh,
                       float* dst, int dstCh, int frames) {
    for (int f = 0; f < frames; ++f) {
        chmap_fold_frame(src + (size_t)f * srcCh, srcCh,
                         dst + (size_t)f * dstCh, dstCh);
    }
}

/* 离散 gather：流（streamCh 宽）→ 引擎缓冲（engCh 宽），按
 * chmap_stream_pos 取声道，映射外声道丢弃、超宽引擎槽清零。 */
inline void chmap_gather_discrete(const float* src, int streamCh,
                                  float* dst, int engCh, int frames) {
    for (int f = 0; f < frames; ++f) {
        for (int c = 0; c < engCh; ++c) {
            const int pos = chmap_stream_pos(engCh, streamCh, c);
            dst[(size_t)f * engCh + c] =
                (pos >= 0 && pos < streamCh) ? src[(size_t)f * streamCh + pos] : 0.0f;
        }
    }
}

/* 离散 scatter：引擎缓冲（engCh 宽）→ 流（streamCh 宽）。整帧
 * 先清零，只按 chmap_stream_pos 回写——同时充当「窄→宽」的
 * 布局放置（上扩）：未被引擎覆盖的流声道保持静音。 */
inline void chmap_scatter_discrete(const float* src, int engCh,
                                   float* dst, int streamCh, int frames) {
    std::memset(dst, 0, (size_t)frames * streamCh * sizeof(float));
    for (int f = 0; f < frames; ++f) {
        for (int c = 0; c < engCh; ++c) {
            const int pos = chmap_stream_pos(engCh, streamCh, c);
            if (pos >= 0 && pos < streamCh) {
                dst[(size_t)f * streamCh + pos] = src[(size_t)f * engCh + c];
            }
        }
    }
}

/* 规范引擎序 → 端点 Windows 掩码序（含任意宽度散射/折叠）。
 * dstMask 非法/未知时回落立体声：先折到 FL/FR，再写端点前两位，其余清零。 */
inline void chmap_mask_remap_frame(const float* in, int srcCh,
                                   float* out, int dstCh,
                                   unsigned dstMask) {
    if (dstCh <= 0 || dstCh > 8) return;
    int map[8];
    const unsigned norm = chmap_mask_normalize(dstCh, dstMask);
    if (norm == 0 || !chmap_mask_win_to_eng(dstCh, norm, map)) {
        if (dstCh == 1) {
            if (srcCh == 1) {
                out[0] = in[0];
            } else {
                float lr[2] = {0.0f, 0.0f};
                chmap_fold_frame(in, srcCh, lr, 2);
                out[0] = 0.5f * (lr[0] + lr[1]);
            }
            return;
        }
        float lr[2] = {0.0f, 0.0f};
        if (srcCh == 1) {
            lr[0] = lr[1] = in[0];
        } else if (srcCh == 2) {
            lr[0] = in[0];
            lr[1] = in[1];
        } else {
            chmap_fold_frame(in, srcCh, lr, 2);
        }
        out[0] = lr[0];
        out[1] = lr[1];
        for (int c = 2; c < dstCh; ++c) out[c] = 0.0f;
        return;
    }
    if (srcCh == dstCh) {
        for (int i = 0; i < dstCh; ++i) out[i] = in[map[i]];
        return;
    }
    float canon[8] = {0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
    chmap_fold_frame(in, srcCh, canon, dstCh);
    for (int i = 0; i < dstCh; ++i) out[i] = canon[map[i]];
}

inline void chmap_mask_remap(const float* src, int srcCh,
                             float* dst, int dstCh,
                             unsigned dstMask, int frames) {
    for (int f = 0; f < frames; ++f) {
        chmap_mask_remap_frame(src + (size_t)f * srcCh, srcCh,
                               dst + (size_t)f * dstCh, dstCh, dstMask);
    }
}

/* 原地把 Windows 掩码序缓冲转成引擎规范序（VAIO 环输入用）。
 * mask 非法/未知时保持原样（调用方按旧行为处理）。 */
inline void chmap_mask_permute_to_engine(float* buf, int ch,
                                         unsigned mask, int frames) {
    if (ch <= 0 || ch > 8) return;
    int map[8];
    const unsigned norm = chmap_mask_normalize(ch, mask);
    if (norm == 0 || !chmap_mask_win_to_eng(ch, norm, map)) return;
    bool identity = true;
    for (int i = 0; i < ch; ++i) {
        if (map[i] != i) {
            identity = false;
            break;
        }
    }
    if (identity) return;
    for (int f = 0; f < frames; ++f) {
        float* p = buf + (size_t)f * ch;
        float tmp[8];
        for (int i = 0; i < ch; ++i) tmp[i] = p[i];
        for (int i = 0; i < ch; ++i) p[map[i]] = tmp[i];
    }
}
