// channel_mask.h — Windows WAVEFORMATEXTENSIBLE 声道掩码与引擎规范序的单一映射表。
//
// 背景（WIN-20／WIN-56，2026-12-28）：VAIO 驱动协商的 dwChannelMask 与
// ASIO WASAPI 汇端点的 dwChannelMask 都按 Windows 位序解释；引擎/流序
// 则按 channel_map.h 的规范序（FL FR C LFE SL SR BL BR 的前 N 位）。
// 两套序在 6/8 宽并不相同（5.1 back 的 BL/BR、7.1 的 BL/BR 与 SL/SR
// 位序），必须在边界显式映射，不能按 nChannels 顺序截断。
//
// 本头不依赖标准库，供内核驱动（01_vaio_driver）、桥、ASIO 驱动与
// channel_map_test 共用。Windows 掩码常量与 ksmedia.h 一致：
//   FL 0x1 FR 0x2 C 0x4 LFE 0x8 BL 0x10 BR 0x20 FLC 0x40 FRC 0x80
//   BC 0x100 SL 0x200 SR 0x400
#pragma once

enum ChMaskWinBits {
    kChMaskWinFL = 0x1,
    kChMaskWinFR = 0x2,
    kChMaskWinC = 0x4,
    kChMaskWinLFE = 0x8,
    kChMaskWinBL = 0x10,
    kChMaskWinBR = 0x20,
    kChMaskWinFLC = 0x40,
    kChMaskWinFRC = 0x80,
    kChMaskWinBC = 0x100,
    kChMaskWinSL = 0x200,
    kChMaskWinSR = 0x400,
    kChMaskWinKnown = 0x7FF
};

enum ChSpeakerId {
    CHSPK_FL = 0,
    CHSPK_FR,
    CHSPK_C,
    CHSPK_LFE,
    CHSPK_SL,
    CHSPK_SR,
    CHSPK_BL,
    CHSPK_BR,
    CHSPK_BC,
    CHSPK_FLC,
    CHSPK_FRC,
    CHSPK_NONE = -1
};

inline int chmap_win_bit_speaker(unsigned bit) {
    switch (bit) {
        case kChMaskWinFL: return CHSPK_FL;
        case kChMaskWinFR: return CHSPK_FR;
        case kChMaskWinC: return CHSPK_C;
        case kChMaskWinLFE: return CHSPK_LFE;
        case kChMaskWinBL: return CHSPK_BL;
        case kChMaskWinBR: return CHSPK_BR;
        case kChMaskWinFLC: return CHSPK_FLC;
        case kChMaskWinFRC: return CHSPK_FRC;
        case kChMaskWinBC: return CHSPK_BC;
        case kChMaskWinSL: return CHSPK_SL;
        case kChMaskWinSR: return CHSPK_SR;
        default: return CHSPK_NONE;
    }
}

/* 按 Windows 掩码位序（从低位到高位）列出扬声器；未知位或超容量返回 -1。 */
inline int chmap_mask_speakers(unsigned mask, int* out, int cap) {
    if ((mask & ~(unsigned)kChMaskWinKnown) != 0) return -1;
    int n = 0;
    for (unsigned bit = 1; bit <= (unsigned)kChMaskWinSR; bit <<= 1) {
        if ((mask & bit) == 0) continue;
        const int spk = chmap_win_bit_speaker(bit);
        if (spk == CHSPK_NONE) return -1;
        if (n >= cap) return -1;
        out[n++] = spk;
    }
    return n;
}

/* 引擎规范序（channel_map.h）：2=FL FR；4=FL FR BL BR；6=FL FR C LFE SL SR；
 * 8=FL FR C LFE SL SR BL BR；奇宽 3/5/7 按 layout_for 的 3.0/5.0/6.1 序。 */
inline int chmap_engine_speaker_at(int ch, int pos) {
    if (pos < 0) return CHSPK_NONE;
    switch (ch) {
        case 1:
            return pos == 0 ? CHSPK_FL : CHSPK_NONE;
        case 2: {
            static const int k[2] = {CHSPK_FL, CHSPK_FR};
            return pos < 2 ? k[pos] : CHSPK_NONE;
        }
        case 3: {
            static const int k[3] = {CHSPK_FL, CHSPK_FR, CHSPK_C};
            return pos < 3 ? k[pos] : CHSPK_NONE;
        }
        case 4: {
            static const int k[4] = {CHSPK_FL, CHSPK_FR, CHSPK_BL, CHSPK_BR};
            return pos < 4 ? k[pos] : CHSPK_NONE;
        }
        case 5: {
            static const int k[5] = {CHSPK_FL, CHSPK_FR, CHSPK_C, CHSPK_SL, CHSPK_SR};
            return pos < 5 ? k[pos] : CHSPK_NONE;
        }
        case 6: {
            static const int k[6] = {CHSPK_FL, CHSPK_FR, CHSPK_C, CHSPK_LFE, CHSPK_SL, CHSPK_SR};
            return pos < 6 ? k[pos] : CHSPK_NONE;
        }
        case 7: {
            static const int k[7] = {CHSPK_FL, CHSPK_FR, CHSPK_C, CHSPK_LFE, CHSPK_SL, CHSPK_SR, CHSPK_BC};
            return pos < 7 ? k[pos] : CHSPK_NONE;
        }
        case 8: {
            static const int k[8] = {CHSPK_FL, CHSPK_FR, CHSPK_C, CHSPK_LFE, CHSPK_SL, CHSPK_SR, CHSPK_BL, CHSPK_BR};
            return pos < 8 ? k[pos] : CHSPK_NONE;
        }
        default:
            return CHSPK_NONE;
    }
}

inline int chmap_engine_pos_of_speaker(int ch, int speaker) {
    if (speaker == CHSPK_NONE) return -1;
    for (int i = 0; i < ch && i < 8; ++i) {
        if (chmap_engine_speaker_at(ch, i) == speaker) return i;
    }
    return -1;
}

/* 各宽度规范 Windows 掩码（与 channel_map.h 规范序对应；8 宽取 7.1 Surround）。 */
inline unsigned chmap_mask_canonical(int ch) {
    switch (ch) {
        case 1: return kChMaskWinC;
        case 2: return kChMaskWinFL | kChMaskWinFR;
        case 3: return kChMaskWinFL | kChMaskWinFR | kChMaskWinC;
        case 4: return kChMaskWinFL | kChMaskWinFR | kChMaskWinBL | kChMaskWinBR;
        case 5: return kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinSL | kChMaskWinSR;
        case 6: return kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinSL | kChMaskWinSR;
        case 7: return kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBC | kChMaskWinSL | kChMaskWinSR;
        case 8: return kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBL | kChMaskWinBR | kChMaskWinSL | kChMaskWinSR;
        default: return 0;
    }
}

/* 校验并返回可接受的掩码；0 表示按宽度取规范掩码；非法/未知返回 0。
 * 已知异序：6 宽 5.1 back(0x3F) 与 5.1 side(0x60F)；8 宽 7.1 wide(0xFF)
 * 与 7.1 surround(0x63F)。4 宽只接受 Quad(0x33)，3.1(0x0F) 属不同布局。 */
inline unsigned chmap_mask_normalize(int ch, unsigned mask) {
    if (ch < 1 || ch > 8) return 0;
    if (mask == 0) return chmap_mask_canonical(ch);
    if ((mask & ~(unsigned)kChMaskWinKnown) != 0) return 0;
    int spk[8];
    const int n = chmap_mask_speakers(mask, spk, 8);
    if (n != ch) return 0;
    switch (ch) {
        case 1: return mask == kChMaskWinC ? mask : 0;
        case 2: return mask == (kChMaskWinFL | kChMaskWinFR) ? mask : 0;
        case 3: return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC) ? mask : 0;
        case 4: return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinBL | kChMaskWinBR) ? mask : 0;
        case 5: return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinSL | kChMaskWinSR) ? mask : 0;
        case 6:
            if (mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBL | kChMaskWinBR)) return mask;
            if (mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinSL | kChMaskWinSR)) return mask;
            return 0;
        case 7:
            return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBC | kChMaskWinSL | kChMaskWinSR) ? mask : 0;
        case 8:
            if (mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBL | kChMaskWinBR | kChMaskWinSL | kChMaskWinSR)) return mask;
            if (mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC | kChMaskWinLFE | kChMaskWinBL | kChMaskWinBR | kChMaskWinFLC | kChMaskWinFRC)) return mask;
            return 0;
        default: return 0;
    }
}

/* Windows 位序位置 i → 引擎规范序位置 map[i]。5.1 back 的 BL/BR 落到
 * 引擎 SL/SR 槽；7.1 wide 的 FLC/FRC 落到引擎 SL/SR 槽；7 宽 BC 从
 * Windows 第 5 位移到引擎第 7 位。
 * 2026-12-30 owner 真机裁定：项目 7.1（0x63F）按 FL FR C LFE SL SR BL BR
 * 顺序直通（8 通道从左向右依次亮起），WAV/设备/VB 总线与引擎同为恒等
 * 映射，不再按 Windows 掩码位序对调 SL/SR 与 BL/BR。 */
inline int chmap_mask_win_to_eng(int ch, unsigned mask, int* map) {
    const unsigned norm = chmap_mask_normalize(ch, mask);
    if (norm == 0) return 0;
    if (ch == 8 && norm == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC |
                            kChMaskWinLFE | kChMaskWinSL | kChMaskWinSR |
                            kChMaskWinBL | kChMaskWinBR)) {
        for (int i = 0; i < 8; ++i) map[i] = i;
        return 1;
    }
    int win[8];
    const int n = chmap_mask_speakers(norm, win, 8);
    if (n != ch) return 0;
    int used[8] = {0};
    for (int i = 0; i < ch; ++i) {
        int spk = win[i];
        int pos = chmap_engine_pos_of_speaker(ch, spk);
        if (pos < 0) {
            if (spk == CHSPK_BL || spk == CHSPK_BR) {
                pos = chmap_engine_pos_of_speaker(ch, spk == CHSPK_BL ? CHSPK_SL : CHSPK_SR);
            } else if (spk == CHSPK_SL || spk == CHSPK_SR) {
                pos = chmap_engine_pos_of_speaker(ch, spk == CHSPK_SL ? CHSPK_BL : CHSPK_BR);
            } else if (spk == CHSPK_FLC || spk == CHSPK_FRC) {
                pos = chmap_engine_pos_of_speaker(ch, spk == CHSPK_FLC ? CHSPK_SL : CHSPK_SR);
            } else if (spk == CHSPK_C && ch == 1) {
                pos = 0;
            }
        }
        if (pos < 0 || pos >= ch || used[pos]) return 0;
        used[pos] = 1;
        map[i] = pos;
    }
    return 1;
}
