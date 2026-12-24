#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
AuraDSP 音频资产自动化数据治理与清洗管线
遵循三大铁律：
1. 外部源（toolchain 配置的 vars.impulse_root）绝对只读；
2. 彻底剔除 .lrc 歌词、压缩包、空文件与损坏文件；
3. 全部脉冲响应统一规范为 .irs 格式，并按声学功能分类；
4. 保证 Core 包与 Full 包使用完全相同的规范相对路径，实现覆盖时的幂等无冲突。
"""

import os
import sys
import shutil
import hashlib
import math
import struct
import json
import re
import tempfile
from pathlib import Path
from collections import defaultdict

# 强制 UTF-8 输出
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8')
    except Exception:
        pass

PROJECT_ROOT = Path(__file__).resolve().parents[3]  # tools/themes/<pkg>/ -> repo


def _impulse_root() -> Path:
    """外部脉冲库根目录：只从 toolchain.json 的 vars.impulse_root 取。

    ENVCFG-1（2026-12-21）：外部资源位置属环境信息，只能在
    toolchain.local.json 配（vars.impulse_root），脚本里不得写死机器路径。
    取不到就明确报错退出——不静默用默认值。
    """
    tools_lib = str(PROJECT_ROOT / "tools" / "lib")
    if tools_lib not in sys.path:
        sys.path.insert(0, tools_lib)
    try:
        import toolchain  # noqa: PLC0415
        value = toolchain.var("impulse_root")
    except Exception as exc:  # noqa: BLE001 —— 带原原因，不误诊为未配置
        raise SystemExit(
            "ERROR: 读取 toolchain 配置失败（%s: %s）——先修配置再跑管线"
            % (type(exc).__name__, exc)) from exc
    if not value:
        raise SystemExit(
            "ERROR: 未配置外部脉冲库目录——在 toolchain.local.json 写 "
            '"vars": {"impulse_root": "<你的脉冲库目录>"}')
    path = Path(value)
    if not path.is_absolute():
        raise SystemExit(
            "ERROR: vars.impulse_root 必须是绝对路径（现为 %r）" % value)
    return path


# 惰性解析（RV22-TLS-17）：import/--help 不得因未配置而 SystemExit；
# 首次真正使用（run_pipeline 或外部访问 SOURCE_IMPULSE_DIR）才解析。
_SOURCE_CACHE = None


def _source_impulse_dir() -> Path:
    global _SOURCE_CACHE
    if _SOURCE_CACHE is None:
        _SOURCE_CACHE = _impulse_root()
    return _SOURCE_CACHE


def __getattr__(name):
    if name == "SOURCE_IMPULSE_DIR":
        return _source_impulse_dir()
    raise AttributeError(name)
RESOURCE_DIR = PROJECT_ROOT / "assets"
LIVEPROG_SRC_DIR = PROJECT_ROOT / "source"

# 杂质后缀黑名单
JUNK_EXTS = {'.lrc', '.rar', '.zip', '.7z', '.url', '.prf', '.txt', '.doc', '.docx', '.exe', '.dll', '.ini'}

# 8 大声学功能类目
CATEGORIES = [
    "01_headphone_correction",
    "02_spatial_3d",
    "03_acoustic_spaces",
    "04_hardware_analog",
    "05_bass_clarity",
    "06_mastering_signatures",
    "07_speaker_devices",
    "08_community_classic",
]

# 分类关键词规则（2026-12-15 重分类：语义优先级 + ASCII 词边界匹配）
CATEGORY_RULES = {
    "01_headphone_correction": [
        "frc", "harman", "diffuse", "freefield", "correction", "target",
        "earphone", "earphones", "headphone", "headphones", "iem", "in-ear", "earpods", "earpod",
        "sennheiser", "akg", "beyerdynamic", "beyer", "shure", "etymotic", "audio-technica",
        "hifiman", "grado", "koss", "ostry", "brainwavz", "soundmagic", "takstar", "ttpod",
        "awei", "ecci", "somic", "fostex", "westone", "jvc", "panasonic", "philips", "pioneer",
        "tdk", "xiaomi", "monoprice", "skullcandy", "ludacris", "kitsound", "bose", "denon",
        "meze", "final", "solid",
        # 2026-12-15 第二轮：识别出的耳机/耳塞产品与校正方案（品牌/型号核对）
        "accudio", "klipsch", "hbs-730", "hd480", "mdr-1r", "hammerhead",
        "beats mixr", "beats pro+beats", "beats solo+beats", "beats urbeats+beats",
        "new beats", "b+other +beats",
        "耳机", "频响校正", "目标曲线", "曲线校准"
    ],
    "02_spatial_3d": [
        "3d", "surround", "hrtf", "binaural", "spatial", "cinema", "panoramic", "virtual",
        "atmos", "dts", "dolby", "srs", "qsound", "ambiophonic", "home theater",
        "virtual speaker", "maxxspace", "soundstage", "widefx", "qsurround", "x-cinema",
        "pro logic", "5.1", "7.1", "wide", "circle", "sphere", "matrix",
        # 2026-12-15 第二轮：驼峰/连写名称的补漏
        "binaural2", "binaural3", "corredhrtf", "corredhrtfcrossfeed", "dolbyhometheater",
        "全景声", "环绕", "空间", "立体声展宽", "虚拟", "影院", "沉浸", "声场", "宽声场", "全景"
    ],
    "03_acoustic_spaces": [
        "hall", "halls", "room", "rooms", "plate", "chamber", "booth", "church", "cathedral",
        "studio", "kitchen", "bathroom", "warehouse", "garage", "cellar", "basement", "lobby",
        "corridor", "hallway", "attic", "balcony", "alley", "reverb", "ambience", "ambient",
        "space", "stage", "theater", "theatre", "club", "parlor", "cell", "stall", "closet",
        "car interior", "van", "limosine", "limousine", "truck", "tunnel", "sewer", "tower",
        "office", "classroom", "prison", "factory", "hangar", "arena", "stadium", "opera",
        "recital", "auditorium", "phonebooth", "phone booth", "phonobooth", "multi vox", "amb", "brite vocal",
        # 2026-12-15 第二轮：Lexicon 300/960L 等硬件混响预设、编号混响库（另见 NAME_PATTERN_RULES）
        "l960", "p108", "p111", "p113", "p121", "p125", "r-880",
        "hall1", "hall2", "room1", "room2", "room3", "plate1", "plate2",
        "binchurch", "z-verb", "blueverb", "eax advanced",
        "大厅", "音乐厅", "教堂", "录音棚", "房间", "混响", "舞台", "车厢", "车内", "现场"
    ],
    "04_hardware_analog": [
        "tube", "valve", "tape", "cassette", "cassete", "studer", "spl", "tubevitalizer",
        "tubeamplifier", "tubebass", "tracks", "urei", "joemeek", "dbx", "line6", "matchless",
        "vox ac", "tweed", "blackface", "pod", "vintage", "analog", "preamp", "transformer",
        "technics",
        # 2026-12-15 第二轮：经典硬件/芯片（品牌与型号）
        "studera80", "fender", "bassman", "vox ac15", "vox ac30",
        "wolfson", "wm8740", "wm8789", "欧胜",
        "电子管", "胆机", "磁带", "调音台", "模拟", "复古", "硬件", "黑胶", "甲类"
    ],
    "05_bass_clarity": [
        "bass", "bassy", "bassboost", "subwoofer", "subbass", "sub bass", "lowend",
        "clearbass", "clearloud", "megabass", "superbass", "hyperbass", "maxxbass", "rbass",
        "activebass", "directbass", "punch", "thump", "impact", "xtremebass", "basswaves",
        "v-shape",
        # 2026-12-15 第二轮：连写/型号类低音名称
        "bass1", "xbass", "crystalbass", "fidelibass", "superiorbass",
        "低音", "重低音", "超重低音", "低频", "轰头", "下潜", "震撼", "弹性", "打击感", "超重", "重低"
    ],
    "06_mastering_signatures": [
        "master", "mastering", "bbe", "sonicmax", "crystalizer", "crystal",
        "clarity", "clarityfx", "exciter", "air", "vocal", "vocals", "treble", "presence",
        "bright", "brighter", "sparkle", "definition", "hifi", "hifiman", "audiophile",
        "maxxaudio", "maxx", "vitamin", "truclarity", "trufidelity", "hi-clarity",
        # 2026-12-15 第二轮：DFX Audio Enhancer 系列
        "dfx",
        "母带", "人声", "通透", "高音", "发烧", "清晰", "靓声", "毒性", "润泽", "解析"
    ],
    "07_speaker_devices": [
        "speaker", "speakers", "cabinet", "monitor", "monitors", "boombox", "television",
        "soundbar", "nearfield", "truspeaker", "microphone", "microphones", "marshall",
        # 2026-12-15 第二轮：音箱品牌（B&W / BeoSound）+ 手机/随身听/声卡厂商内置调音
        "b&w", "beosound", "beo-str44", "creative",
        "xperia", "xperiaclearaudio", "walkman", "sony ericsson", "sony equ",
        "sony eq", "sony effects off", "sony 醇音", "sonycb10cseq100",
        "htc beats", "htc rev2", "htc one x", "htc_t329d", "htcone-beats",
        "htc boomsound", "htc butterfly", "htc harman",
        "samsung", "nokia", "lenovo", "vivo", "vivox1st", "ipod", "zune", "realtek",
        "扬声器", "音箱", "监听", "喇叭", "车机", "收音机", "电视", "麦克风"
    ],
}

# 2026-12-15 第二轮：名称正则规则（与关键词同样按 CATEGORY_PRIORITY 顺序应用）
# 03_acoustic_spaces 的 ViPER 编号混响库（"01 Beetle Interior" / "3.1 Snare Gate"）
NAME_PATTERN_RULES = {
    "03_acoustic_spaces": [r"^\d{2} ", r"^\d\.\d "],
}

# 分类判定优先级（2026-12-15 重分类）：强特征先归，再逐级泛化
CATEGORY_PRIORITY = [
    "04_hardware_analog",
    "02_spatial_3d",
    "03_acoustic_spaces",
    "07_speaker_devices",
    "05_bass_clarity",
    "06_mastering_signatures",
    "01_headphone_correction",
]

# 名称级人工覆盖（名称含噪声词但语义明确）
NAME_OVERRIDES = {
    # Beats 耳机型号校正（+beats 基底）归耳机校正；+dolby/srs 为空间混合
    "beats studio+beats": "01_headphone_correction",
    "beats studio+dolby": "02_spatial_3d",
    "SpeakerB&ODolbyHomeTheaterV4": "02_spatial_3d",
    "beats studio+srs": "02_spatial_3d",
    # 2026-12-15 第二轮：驼峰/连写名称的精确覆盖
    "HTC": "07_speaker_devices",
    "vivox1stHIFIBBE32bit+12db": "07_speaker_devices",
    "vivox1stHIFIBBE降噪 12db": "07_speaker_devices",
    "Accudio ((48kHz Z.E.)) Earpods HIFI": "01_headphone_correction",
    "Accudio ((48kHz Z.E.)) MDR-E9LP HIFI": "01_headphone_correction",
    "Accudio ((48kHz Z.E.)) MDR-XB500 HIFI": "01_headphone_correction",
    "Accudio ((48kHz Z.E.)) XBA-H3 HIFI": "01_headphone_correction",
}

# 常见耳机品牌识别列表 (完整扩充)
KNOWN_BRANDS = [
    "SONY", "Sennheiser", "Audio-Technica", "AKG", "Beyerdynamic", "Shure", "Philips", "Beats",
    "Apple", "Bose", "JBL", "HiFiMAN", "Fostex", "Etymotic", "Final", "Bowers & Wilkins", "Bang & Olufsen",
    "Denon", "Pioneer", "JVC", "V-MODA", "Grado", "Marshall", "Koss", "Edifier", "Moondrop",
    "Meze", "Campfire", "Creative", "Plantronics", "Anker", "1MORE", "KZ", "FiiO", "TinHiFi",
    "CRESYN", "JAYS", "Klipsch", "LG", "Monster", "Logitech", "Ultimate Ears", "Panasonic",
    "Samsung", "Skullcandy", "Sol Republic", "SteelSeries", "TDK", "Westone", "Xiaomi", "Yamaha",
    "Huawei", "HTC", "Nokia", "SoundMAGIC", "Oppo", "Vivo", "OnePlus"
]


def inspect_wav_header(file_path: Path):
    """按实际魔数分派体检（TLS-154）：RIFF/WAVE 须有合法 fmt 与非空
    data 块；FLAC 须有 fLaC + STREAMINFO。旧实现 FLAC 恒判损坏、
    无 fmt 的坏 WAV 用编造默认值全放行。"""
    try:
        size = file_path.stat().st_size
        if size < 128:
            return None
        with open(file_path, "rb") as f:
            head = f.read(12)
            if len(head) < 12:
                return None
            if head[0:4] == b"fLaC":
                return _inspect_flac(f, size)
            if head[0:4] != b"RIFF" or head[8:12] != b"WAVE":
                return None
            fmt = None
            data_size = None
            f.seek(12)
            while True:
                chunk_header = f.read(8)
                if len(chunk_header) < 8:
                    break
                chunk_id, chunk_size = struct.unpack("<4sI", chunk_header)
                if chunk_id == b"fmt ":
                    fmt_data = f.read(min(chunk_size, 16))
                    if len(fmt_data) < 16:
                        return None
                    fmt = struct.unpack("<HHIIHH", fmt_data[:16])
                    # 跳过 fmt 剩余字节与奇数填充
                    f.seek(chunk_size - len(fmt_data)
                           + (chunk_size & 1), 1)
                elif chunk_id == b"data":
                    data_size = chunk_size
                    break
                else:
                    f.seek(chunk_size + (chunk_size & 1), 1)
            if fmt is None or not data_size:
                return None
            audio_format, channels, sample_rate, _br, _ba, bits = fmt
            if not (1 <= channels <= 64) or sample_rate <= 0 \
                    or bits not in (8, 16, 24, 32, 64):
                return None
            return {
                "valid": True,
                "size_bytes": size,
                "channels": channels,
                "sample_rate": sample_rate,
                "bits_per_sample": bits,
            }
    except Exception:
        return None


def _inspect_flac(f, size):
    """FLAC 体检：首个 metadata block 必须是 STREAMINFO(34B)，
    从中解析采样率/声道/位深并校验非零。"""
    f.seek(4)
    block_head = f.read(4)
    if len(block_head) < 4:
        return None
    block_type = block_head[0] & 0x7F
    block_len = int.from_bytes(block_head[1:4], "big")
    if block_type != 0 or block_len < 34:
        return None
    info = f.read(34)
    if len(info) < 34:
        return None
    packed = int.from_bytes(info[10:18], "big")
    sample_rate = packed >> 44
    channels = ((packed >> 41) & 0x7) + 1
    bits = ((packed >> 36) & 0x1F) + 1
    if sample_rate <= 0 or not (1 <= channels <= 8) or bits <= 0:
        return None
    return {
        "valid": True,
        "size_bytes": size,
        "channels": channels,
        "sample_rate": sample_rate,
        "bits_per_sample": bits,
    }


def is_valid_vdc_text(text: str) -> bool:
    """VDC 结构校验（TLS-155，与 cal2vdc/引擎 DDCParser 同口径）：
    SR_44100 与 SR_48000 两段齐备、每段系数个数为 5 的倍数且
    全部可解析为有限浮点。旧实现只查 size>32，任意文本入包。"""
    import math
    if not text:
        return False
    for rate in (44100, 48000):
        key = "SR_%d:" % rate
        idx = text.find(key)
        if idx < 0:
            return False
        seg = text[idx + len(key):]
        nxt = seg.find("SR_")
        if nxt >= 0:
            seg = seg[:nxt]
        nums = [s for s in seg.strip().strip(",").split(",") if s.strip()]
        if not nums or len(nums) % 5 != 0:
            return False
        try:
            vals = [float(s) for s in nums]
        except ValueError:
            return False
        if not all(math.isfinite(v) for v in vals):
            return False
    return True


def disambiguate_collisions(items):
    """同 relative_path/id 冲突消歧（TLS-153）：同路径同内容去重；
    同路径不同内容按内容哈希后缀改名（确定性），id 同步消歧。
    旧实现后写覆盖先写，现行 manifest 实测 46 组重复。"""
    out = []
    by_path = {}
    used_ids = set()
    for item in items:
        item = dict(item)
        rel = item["relative_path"]
        h = item.get("hash_md5", "")
        if rel in by_path:
            if by_path[rel].get("hash_md5") == h:
                continue  # 同路径同内容：真重复，去重
            stem, dot, ext = rel.rpartition(".")
            suffix = "-" + (h[:8] or "dup")
            new_rel = (stem + suffix + dot + ext) if dot else rel + suffix
            n = 2
            while new_rel in by_path:
                new_rel = ((stem + suffix + "-%d" % n + dot + ext)
                           if dot else rel + suffix + "-%d" % n)
                n += 1
            item["relative_path"] = new_rel
            rel = new_rel
        if item.get("id") in used_ids:
            item["id"] = item["id"] + "-" + (h[:8] or "dup")
            n = 2
            while item["id"] in used_ids:
                item["id"] = item["id"] + "-%d" % n
                n += 1
        by_path[rel] = item
        if item.get("id"):
            used_ids.add(item["id"])
        out.append(item)
    return out


def calculate_md5(file_path: Path) -> str:
    h = hashlib.md5()
    with open(file_path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()


def clean_filename(name: str) -> str:
    """清理文件名中的垃圾前缀与后缀，修复乱码"""
    # 1. 尝试修复 cp1252/latin1 还原 GBK
    fixed = name
    for enc in ['cp1252', 'latin1', 'iso-8859-1']:
        try:
            raw = name.encode(enc)
            for dec in ['gbk', 'gb18030', 'utf-8']:
                try:
                    cand = raw.decode(dec)
                    if any('\u4e00' <= ch <= '\u9fff' for ch in cand) and not any(ch in cand for ch in ['ŷ', 'ṷ', 'Ϊ', 'Ã', 'Â']):
                        fixed = cand
                        break
                except Exception:
                    pass
        except Exception:
            pass
    
    # 2. 去除尾部原扩展名
    stem = re.sub(r'\.(wav|irs|flac)$', '', fixed, flags=re.IGNORECASE)
    
    # 3. 剥离无意义冗余标签
    stem = re.sub(r'^\[(VIPER4Android|JamesDSP|IR|WAV|IRS)\][\s_-]*', '', stem, flags=re.IGNORECASE)
    stem = re.sub(r'[\s_-]*(Viper|JamesDSP)$', '', stem, flags=re.IGNORECASE)
    
    # 4. 去除多余括号中包含的损坏字符
    stem = stem.replace('\ufffd', '').strip()
    if not stem:
        stem = "Classic_Tuning"
        
    return stem


def score_candidate_name(file_path: Path, stem: str) -> int:
    """在重复的多个副本中为候选文件名打分，最高分者胜出成为主本"""
    score = 0
    # 惩罚项
    if '\ufffd' in stem:
        score -= 1000
    if stem.isdigit():
        score -= 50
    if len(stem) < 3:
        score -= 30
    if stem.startswith("New ") or stem.startswith("Copy"):
        score -= 20
        
    # 奖励项
    if any('\u4e00' <= ch <= '\u9fff' for ch in stem):
        score += 40  # 清晰中文加分
    if any(k in stem.lower() for k in ["clearloud", "harman", "dts", "sony", "sennheiser", "bass", "hall", "master"]):
        score += 30
    if " " in stem or "-" in stem or "+" in stem:
        score += 15  # 有词汇间隔加分
    score += min(len(stem), 40)  # 适当长度加分
    
    # 路径来源偏好 (Convolver > JamesDSP > ViPER)
    p_str = str(file_path).lower()
    if "convolver" in p_str:
        score += 10
    return score


def _kw_match(keyword: str, text_lower: str) -> bool:
    """关键词匹配（TLS-155）：纯 ASCII 关键词要求两侧非字母数字
    （词边界），杜绝 car 命中 Cardioid、lg 命中 algorithm 的裸
    子串误判；含中文的关键词按子串匹配。"""
    kw = keyword.lower()
    if kw.isascii():
        pattern = r"(?<![a-z0-9])" + re.escape(kw) + r"(?![a-z0-9])"
        return re.search(pattern, text_lower) is not None
    return kw in text_lower


def classify_ir(clean_name: str, rel_path_str: str) -> str:
    """基于名称与语义进行 8 大声学功能类目映射（2026-12-15 重分类规则）。

    按 CATEGORY_PRIORITY 逐类匹配；只用文件名（不把源相对路径拼入匹配
    文本，避免来源目录名污染判定）；未命中归 08_community_classic。
    """
    if clean_name in NAME_OVERRIDES:
        return NAME_OVERRIDES[clean_name]
    text = clean_name.lower()
    for cat in CATEGORY_PRIORITY:
        for pat in NAME_PATTERN_RULES.get(cat, []):
            if re.search(pat, clean_name):
                return cat
        keywords = CATEGORY_RULES.get(cat, [])
        for kw in keywords:
            if _kw_match(kw, text):
                return cat
    return "08_community_classic"


def extract_brand_for_ddc(file_path: Path) -> str:
    """从 VDC 路径或文件名推导品牌"""
    p_str = str(file_path).lower()
    for b in KNOWN_BRANDS:
        if _kw_match(b, p_str):
            return b
    # 从父文件夹推导
    parent_name = file_path.parent.name
    if parent_name and parent_name not in ["DDC", "DDC-Orig", "Impulse"]:
        return parent_name
    return "Others"


class EmptySourceError(RuntimeError):
    pass


# TLS-152：残缺源下限——本次条目数低于上次 manifest 同类的该比例时中止。
MIN_COUNT_RATIO = 0.5


def manifest_type_counts(items):
    """按 type 统计旧 manifest 条目数（convolver/ddc/liveprog）。"""
    counts = {"convolver": 0, "ddc": 0, "liveprog": 0}
    for item in items:
        if not isinstance(item, dict):
            continue
        kind = item.get("type")
        if kind in counts:
            counts[kind] += 1
    return counts


def guard_execute_counts(ir_count, ddc_count, liveprog_count,
                         allow_empty=False, force=False,
                         baseline_counts=None):
    """TLS-152：--execute 落盘前要求三类源非空且不骤降。

    .irs/.vdc 在 .gitignore 内，空/残缺源覆盖 assets/ 与 manifest 后
    无法用 git 恢复；确认空跑必须显式 --allow-empty。若旧 manifest 可读，
    本次任一类条目数低于上次的 50% 也中止，确认覆盖必须显式 --force。
    """
    if allow_empty:
        return
    missing = []
    if ir_count <= 0:
        missing.append("脉冲(.irs)")
    if ddc_count <= 0:
        missing.append("耳机校准(.vdc)")
    if liveprog_count <= 0:
        missing.append("Liveprog(.eel)")
    if missing:
        raise EmptySourceError(
            "源集合为空（%s）：--execute 会覆盖 assets/ 且 .irs/.vdc 不在 "
            "git 跟踪内，已中止。确认要空跑请加 --allow-empty。"
            % "、".join(missing))
    if force or not baseline_counts:
        return
    shortfalls = []
    for key, count, label in (
        ("convolver", ir_count, "脉冲(.irs)"),
        ("ddc", ddc_count, "耳机校准(.vdc)"),
        ("liveprog", liveprog_count, "Liveprog(.eel)"),
    ):
        base = baseline_counts.get(key, 0)
        if base <= 0:
            continue
        minimum = max(1, int(math.ceil(base * MIN_COUNT_RATIO)))
        if count < minimum:
            shortfalls.append(
                "%s %d/%d（低于上次 %d 的 %d%%）"
                % (label, count, base, base, int(MIN_COUNT_RATIO * 100)))
    if shortfalls:
        raise EmptySourceError(
            "源集合数量骤降（%s）：--execute 会覆盖 assets/ 且 .irs/.vdc 不在 "
            "git 跟踪内，已中止。确认要覆盖请加 --force。"
            % "、".join(shortfalls))


def write_json_atomic(path, data):
    """TLS-152：同目录临时文件 + os.replace，失败不毁旧清单。"""
    tmp = path.with_name(path.name + ".tmp")
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2, ensure_ascii=False)
        os.replace(tmp, path)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def copy_file_atomic(src, dest):
    """TLS-152：产物文件原子落盘（同目录临时文件 + os.replace）。

    旧实现 shutil.copy2 原地覆盖：中途失败/断电会把旧产物截断成
    半截文件，且 .irs/.vdc 不在 git 跟踪内无从恢复。临时文件与
    目标同目录，保证 os.replace 是同文件系统原子改名；copy2 到
    临时文件保留源的权限位与时间戳，语义与原 copy2 一致。
    """
    dest = Path(dest)
    dest.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        dir=str(dest.parent), prefix=".auradsp-tmp-", suffix=".part")
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        shutil.copy2(src, tmp)
        os.replace(tmp, dest)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def read_old_manifest_items(manifest_path):
    """TLS-152：重建前读旧清单。返回 (items, error)。

    清单不存在 -> ([], None)（首次运行）；清单损坏/结构不对 ->
    ([], 原因)，调用方据此跳过陈旧清理（读不懂旧清单就绝不删
    文件）并警告手工条目可能被抹掉而无法点名。
    """
    manifest_path = Path(manifest_path)
    if not manifest_path.exists():
        return [], None
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return [], "%s: %s" % (type(exc).__name__, exc)
    if not isinstance(data, dict) or not isinstance(
            data.get("items"), list):
        return [], "旧清单结构异常（无 items 列表）"
    return [i for i in data["items"] if isinstance(i, dict)], None


def _rel_key(relative_path):
    return str(relative_path).replace("\\", "/").strip("/").casefold()


def dropped_manifest_items(old_items, new_relative_paths,
                           new_ids=None):
    """旧清单中本次不再产出的条目（陈旧产物 + 可能的手工条目）。

    清单无手工/生成标记，无法判定条目来源——调用方须把返回清单
    全部打印警告（手工追加条目重跑会被抹掉，点名让用户可恢复）。
    大小写不敏感比对：Windows 上 A.irs 与 a.irs 同文件，本次产出
    A.irs 时旧 a.irs 不是陈旧、更不能删（删的是新文件）。
    """
    new_keys = {_rel_key(p) for p in new_relative_paths}
    dropped = []
    seen = set()
    for item in old_items:
        rel = item.get("relative_path")
        if not isinstance(rel, str) or not rel:
            continue
        key = _rel_key(rel)
        if (key, item.get("id")) in seen:
            continue
        if key in new_keys and (new_ids is None
                                or item.get("id") in new_ids):
            continue
        # 路径本次仍产出但 id 不在新清单：手工条目被生成条目顶替，
        # 条目会被抹掉须警告；文件是新产物，remove_stale_files
        # 的围栏会跳过删除。
        seen.add((key, item.get("id")))
        dropped.append(item)
    return dropped


def report_dropped_items(dropped):
    """打印将被抹掉的旧条目警告清单（TLS-152 手工条目口径）。"""
    if not dropped:
        return
    print("  [!] 警告：旧 manifest 中 %d 条将被新清单抹掉"
          "（含可能的手工追加条目——清单无来源标记无法判定，"
          "如需保留请在重跑后重新追加）：" % len(dropped))
    for item in dropped:
        print("      - %s %s" % (item.get("id", "?"),
                                 item.get("relative_path", "?")))


def remove_stale_files(resource_dir, dropped_items,
                       new_relative_paths=()):
    """TLS-152：删除旧清单中本次不再产出的产物文件。

    安全围栏：只删目标目录内的普通文件/符号链接本身；relative_path
    为绝对路径、含 ..、解析后逃出目标目录、指向 manifest.json 或
    本次新产出路径的，一律跳过并报原因。目录不递归删（只在删空后
    顺带 rmdir 空父目录，止于目标目录）。返回 (removed, skipped)，
    skipped 为 (relative_path, 原因) 列表。
    """
    root = Path(resource_dir).resolve()
    new_keys = {_rel_key(p) for p in new_relative_paths}
    removed = []
    skipped = []
    for item in dropped_items:
        rel = item.get("relative_path")
        if not isinstance(rel, str) or not rel:
            skipped.append((str(rel), "relative_path 缺失/非字符串"))
            continue
        norm = rel.replace("\\", "/")
        parts = [p for p in norm.split("/") if p not in ("", ".")]
        if (norm.startswith("/") or ".." in parts
                or (len(norm) >= 2 and norm[1] == ":")
                or not parts):
            skipped.append((rel, "路径越界（绝对路径或含 ..）"))
            continue
        if _rel_key(rel) in new_keys:
            skipped.append((rel, "本次仍产出（大小写变体）"))
            continue
        if parts == ["manifest.json"]:
            skipped.append((rel, "manifest.json 本身不删"))
            continue
        dest = root.joinpath(*parts)
        # 父目录解析后必须仍在目标目录内（防父级符号链接逃逸）；
        # 末级是符号链接时只删链接本身，不跟随到目标。
        parent = dest.parent.resolve()
        if parent != root and root not in parent.parents:
            skipped.append((rel, "父目录逃出目标目录"))
            continue
        if dest.is_symlink():
            dest.unlink()
            removed.append(rel)
        elif not dest.exists():
            skipped.append((rel, "文件已不存在"))
            continue
        elif not dest.is_file():
            skipped.append((rel, "非普通文件，不删"))
            continue
        else:
            resolved = dest.resolve()
            if root not in resolved.parents:
                skipped.append((rel, "解析后逃出目标目录"))
                continue
            dest.unlink()
            removed.append(rel)
        # 顺带清掉变空的父目录链（止于目标目录，非空即停）
        cursor = dest.parent
        while cursor != root and root in cursor.resolve().parents:
            try:
                cursor.rmdir()
            except OSError:
                break
            cursor = cursor.parent
    return removed, skipped


def plan_liveprog_items():
    """枚举 Liveprog 源（不落盘），供 execute 前的空源下限判定。"""
    items = []
    if not LIVEPROG_SRC_DIR.exists():
        return items
    for r, _, fs in os.walk(LIVEPROG_SRC_DIR):
        for f in fs:
            if not f.endswith('.eel'):
                continue
            src_f = Path(r) / f
            cat = "utility"
            p_lower = str(src_f).lower()
            if "filter" in p_lower or "eq" in p_lower:
                cat = "filters_eq"
            elif ("dynamic" in p_lower or "comp" in p_lower
                  or "drx" in p_lower):
                cat = "dynamics"
            elif ("spatial" in p_lower or "stereo" in p_lower
                  or "width" in p_lower):
                cat = "spatial_stereo"
            elif ("reverb" in p_lower or "hadamard" in p_lower
                  or "fdn" in p_lower):
                cat = "reverb"
            elif ("mod" in p_lower or "chorus" in p_lower
                  or "flange" in p_lower):
                cat = "modulation_time"
            elif "distort" in p_lower or "lofi" in p_lower:
                cat = "distortion_lofi"
            items.append({
                "id": "eel-%s" % hashlib.md5(
                    f.encode('utf-8')).hexdigest()[:8],
                "src_path": str(src_f),
                "relative_path": "liveprog/%s/%s" % (cat, f),
                "category": cat,
                "name": f[:-4],
                "filename": f,
            })
    return items


def materialize_liveprog(items):
    out = []
    for item in items:
        dest = RESOURCE_DIR / item["relative_path"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        copy_file_atomic(item["src_path"], dest)
        out.append({
            "id": item.get("id") or "eel-%s" % hashlib.md5(
                item["filename"].encode('utf-8')).hexdigest()[:8],
            "type": "liveprog",
            "category": item["category"],
            "name": item["name"],
            "relative_path": item["relative_path"],
            "hash_md5": calculate_md5(dest),
            "tier": "core",
        })
    return out


def run_pipeline(dry_run: bool = True, allow_empty: bool = False,
                 force: bool = False):
    global SOURCE_IMPULSE_DIR
    if "SOURCE_IMPULSE_DIR" not in globals():
        SOURCE_IMPULSE_DIR = _source_impulse_dir()
    print(f"=== AuraDSP 音频资产自动化数据治理管线启动 ===")
    print(f"源路径 (只读): {SOURCE_IMPULSE_DIR}")
    print(f"目标工程路径: {RESOURCE_DIR}")
    print(f"执行模式: {'[DRY-RUN 预检模拟]' if dry_run else '[正式落盘执行]'}\n")

    if not SOURCE_IMPULSE_DIR.exists():
        print(f"错误: 原始目录不存在: {SOURCE_IMPULSE_DIR}")
        return

    # 1. 扫描与体检
    print("1. 正在深度只读扫描 Impulse 目录...")
    ir_groups = defaultdict(list)  # md5 -> list of (path, meta)
    ddc_groups = defaultdict(list) # md5 -> list of path
    junk_count = 0
    corrupt_count = 0
    total_scanned = 0

    for root, _, files in os.walk(SOURCE_IMPULSE_DIR):
        for f in files:
            total_scanned += 1
            f_path = Path(root) / f
            ext = f_path.suffix.lower()

            # 过滤杂质
            if ext in JUNK_EXTS or f_path.stat().st_size == 0:
                junk_count += 1
                continue

            # 处理 DDC (.vdc)：结构校验（TLS-155），任意文本不再入包
            if ext == '.vdc':
                try:
                    vdc_text = f_path.read_text(
                        encoding="utf-8", errors="strict")
                except (OSError, UnicodeDecodeError):
                    vdc_text = ""
                if is_valid_vdc_text(vdc_text):
                    h = calculate_md5(f_path)
                    ddc_groups[h].append(f_path)
                else:
                    corrupt_count += 1
                continue

            # 处理脉冲 (.wav / .irs / .flac)
            if ext in ['.wav', '.irs', '.flac']:
                meta = inspect_wav_header(f_path)
                if not meta:
                    corrupt_count += 1
                    continue
                h = calculate_md5(f_path)
                ir_groups[h].append((f_path, meta))
            else:
                junk_count += 1

    print(f"扫描完毕: 发现 {total_scanned} 个文件")
    print(f"  • 杂质/歌词/空文件: {junk_count} 个 (已彻底过滤剔除)")
    print(f"  • 损坏/非法音频头: {corrupt_count} 个 (已安全拦截)")
    print(f"  • 有效唯一脉冲文件 (MD5): {len(ir_groups)} 个 (原始包含 {sum(len(v) for v in ir_groups.values())} 份，去重率 {100 - len(ir_groups)*100/max(1, sum(len(v) for v in ir_groups.values())):.1f}%)")
    print(f"  • 有效唯一耳机 DDC (MD5): {len(ddc_groups)} 个 (原始包含 {sum(len(v) for v in ddc_groups.values())} 份，去重率 {100 - len(ddc_groups)*100/max(1, sum(len(v) for v in ddc_groups.values())):.1f}%)")

    # 2. 脉冲响应文件决议与分类
    print("\n2. 正在决议主本并进行声学分类 (全部统一为 .irs)...")
    final_ir_items = []
    category_counts = defaultdict(int)


    for md5_hash, entries in ir_groups.items():
        # 在多个副本中选出最佳主本
        best_path, best_meta = entries[0]
        best_score = -9999
        best_clean_name = clean_filename(best_path.name)

        for p, m in entries:
            clean_s = clean_filename(p.name)
            score = score_candidate_name(p, clean_s)
            if score > best_score:
                best_score = score
                best_path = p
                best_meta = m
                best_clean_name = clean_s

        # 归类
        rel_str = str(best_path.relative_to(SOURCE_IMPULSE_DIR))
        cat = classify_ir(best_clean_name, rel_str)
        category_counts[cat] += 1

        # 统一输出扩展名为 .irs
        target_filename = f"{best_clean_name}.irs"
        rel_target_path = f"convolver/{cat}/{target_filename}"

        final_ir_items.append({
            "id": f"ir-{cat[:2]}-{hashlib.md5(best_clean_name.encode('utf-8')).hexdigest()[:8]}",
            "type": "convolver",
            "category": cat,
            "name": best_clean_name,
            "relative_path": rel_target_path,
            "src_path": str(best_path),
            "hash_md5": md5_hash,
            "sample_rate": best_meta["sample_rate"],
            "channels": best_meta["channels"],
            "bits_per_sample": best_meta["bits_per_sample"],
            "size_bytes": best_meta["size_bytes"],
            "score": best_score,
            "tier": "full"
        })

    # 为每个分类选取 top 4 作为 Core 核心代表（8 大分类 * 4 = 32 款）
    ir_by_cat = defaultdict(list)
    for it in final_ir_items:
        ir_by_cat[it["category"]].append(it)

    core_assigned = 0
    for cat in CATEGORIES:
        sorted_cat = sorted(ir_by_cat[cat], key=lambda x: x["score"], reverse=True)
        for it in sorted_cat[:4]:
            it["tier"] = "core"
            core_assigned += 1

    for cat in CATEGORIES:
        print(f"  • [{cat}] {category_counts[cat]} 款脉冲 (含 4 款核心精选)")

    # 3. DDC 耳机校准决议与分类
    print("\n3. 正在整理 441 款耳机校准 DDC 文件...")
    final_ddc_items = []
    brand_counts = defaultdict(int)

    for md5_hash, paths in ddc_groups.items():
        # 选取名字最好的
        best_p = max(paths, key=lambda x: len(x.stem))
        brand = extract_brand_for_ddc(best_p)
        brand_counts[brand] += 1
        clean_model = best_p.stem.strip()
        
        rel_target_path = f"ddc/{brand}/{clean_model}.vdc"
        is_core_ddc = brand in ["SONY", "Sennheiser", "Apple", "Audio-Technica", "AKG", "Beyerdynamic"] and brand_counts[brand] <= 10

        final_ddc_items.append({
            "id": f"ddc-{hashlib.md5(f'{brand}-{clean_model}'.encode('utf-8')).hexdigest()[:8]}",
            "type": "ddc",
            "brand": brand,
            "model": clean_model,
            "relative_path": rel_target_path,
            "src_path": str(best_p),
            "hash_md5": md5_hash,
            "size_bytes": best_p.stat().st_size,
            "tier": "core" if is_core_ddc else "full"
        })

    print(f"  • 共归纳 {len(final_ddc_items)} 款耳机校准，涵盖 {len(brand_counts)} 个品牌")
    top_brands = sorted(brand_counts.items(), key=lambda x: x[1], reverse=True)[:8]
    print(f"  • 主要品牌分布: {', '.join(f'{b} ({c}款)' for b, c in top_brands)}")

    # 3.5 冲突消歧（TLS-153）：同名不同内容不再撞同一 relative_path
    # 后写覆盖；落盘与 manifest 都以消歧后的清单为准。
    _before = len(final_ir_items) + len(final_ddc_items)
    _combined = disambiguate_collisions(final_ir_items + final_ddc_items)
    final_ir_items = [i for i in _combined if i["type"] == "convolver"]
    final_ddc_items = [i for i in _combined if i["type"] == "ddc"]
    if len(_combined) != _before:
        print(f"  • 冲突消歧: {_before} -> {len(_combined)} 条"
              f"（同路径同内容去重 {_before - len(_combined)} 条）")

    # 4. 统计与清单
    core_ir_count = sum(1 for item in final_ir_items if item["tier"] == "core")
    core_ddc_count = sum(1 for item in final_ddc_items if item["tier"] == "core")
    print(f"\n分级统计:")
    print(f"  • Core 核心包精选: {core_ir_count} 款 .irs 脉冲 + {core_ddc_count} 款耳机 DDC + 全量 Liveprog 脚本")
    print(f"  • Full 全量一体包: {len(final_ir_items)} 款 .irs 脉冲 + {len(final_ddc_items)} 款耳机 DDC")

    liveprog_plan = plan_liveprog_items()
    print(f"  • 计划同步 {len(liveprog_plan)} 款官方 EEL 脚本")

    # TLS-152：重建前读旧清单，算出本次不再产出的条目（陈旧产物
    # + 可能的手工条目）。dry-run 只预告警告清单；execute 在落盘
    # 前打印、manifest 原子替换后再删陈旧文件。旧清单读不懂时
    # 不做陈旧清理（绝不凭坏清单删文件）。
    manifest_path = RESOURCE_DIR / "manifest.json"
    old_items, old_manifest_error = read_old_manifest_items(manifest_path)
    baseline_counts = (None if old_manifest_error or not old_items
                       else manifest_type_counts(old_items))
    new_relative_paths = (
        [i["relative_path"] for i in final_ir_items]
        + [i["relative_path"] for i in final_ddc_items]
        + [i["relative_path"] for i in liveprog_plan])
    new_ids = ({i["id"] for i in final_ir_items}
               | {i["id"] for i in final_ddc_items}
               | {i["id"] for i in liveprog_plan})
    dropped_items = ([] if old_manifest_error else
                     dropped_manifest_items(old_items,
                                            new_relative_paths,
                                            new_ids))
    if old_manifest_error:
        print("  [!] 警告：旧 manifest 不可读（%s），本次跳过陈旧"
              "清理；旧条目（含手工追加）将被新清单抹掉且无法点名。"
              % old_manifest_error)

    if dry_run:
        report_dropped_items(dropped_items)
        print("\n>>> DRY-RUN 检查通过！无任何错误，未向磁盘写入文件。")
        print("若要正式执行落盘治理，请运行: python clean_and_organize.py --execute")
        return

    # TLS-152：落盘前先验空源/骤降下限，任何写入之前中止。
    guard_execute_counts(len(final_ir_items), len(final_ddc_items),
                         len(liveprog_plan), allow_empty=allow_empty,
                         force=force, baseline_counts=baseline_counts)
    report_dropped_items(dropped_items)

    # 5. 正式落盘执行
    print(f"\n5. 开始正式向工程盘落盘 ({RESOURCE_DIR})...")
    RESOURCE_DIR.mkdir(parents=True, exist_ok=True)

    # 5.1 复制脉冲文件并统一命名为 .irs
    written_irs = 0
    for item in final_ir_items:
        dest = RESOURCE_DIR / item["relative_path"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        copy_file_atomic(item["src_path"], dest)
        written_irs += 1
        if written_irs % 500 == 0:
            print(f"  [落盘进度] 已写入 {written_irs}/{len(final_ir_items)} 款 .irs 脉冲...")

    # 5.2 复制 DDC 文件
    for item in final_ddc_items:
        dest = RESOURCE_DIR / item["relative_path"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        copy_file_atomic(item["src_path"], dest)

    # 5.3 整理 Liveprog 脚本（计划已在落盘前枚举并过空源下限）
    print("\n5.3 正在同步官方 Liveprog EEL2 脚本到 assets/liveprog...")
    liveprog_items = materialize_liveprog(liveprog_plan)
    print(f"  • 已同步 {len(liveprog_items)} 款官方 EEL 脚本")

    # 5.4 生成全局索引清单 manifest.json
    print("\n5.4 正在生成标准 manifest.json 清单...")
    all_manifest_items = []
    for item in final_ir_items:
        clean_entry = {k: v for k, v in item.items() if k != "src_path"}
        all_manifest_items.append(clean_entry)
    for item in final_ddc_items:
        clean_entry = {k: v for k, v in item.items() if k != "src_path"}
        all_manifest_items.append(clean_entry)
    all_manifest_items.extend(liveprog_items)

    manifest_data = {
        "schema_version": "1.0.0",
        "project": "AuraDSP",
        "build_date": "2026-10-11T16:30:00Z",
        "description": "AuraDSP 统一声学分发资源库 (去重清洗纯净版，脉冲统一为 .irs 格式)",
        "summary": {
            "total_convolver": len(final_ir_items),
            "total_ddc": len(final_ddc_items),
            "total_liveprog": len(liveprog_items),
            "core_convolver": core_ir_count,
            "core_ddc": core_ddc_count,
        },
        "conflict_safety_policy": {
            "canonical_relative_paths": True,
            "idempotent_overwrite": True,
            "user_data_isolation": "user_data/ 永久隔离保护",
            "state_decoupled": "用户偏好保存在 user_data/resource_preferences.json"
        },
        "items": all_manifest_items
    }

    write_json_atomic(manifest_path, manifest_data)

    # 5.5 陈旧产物清理（TLS-152）：manifest 已原子替换后才删旧
    # 条目文件——中途崩溃至多留孤儿文件，不留指向已删文件的清单。
    if dropped_items:
        removed, skipped = remove_stale_files(
            RESOURCE_DIR, dropped_items, new_relative_paths)
        print(f"  • 陈旧产物清理: 删除 {len(removed)} 个旧文件")
        for rel, reason in skipped:
            print(f"      [!] 跳过 {rel}（{reason}）")

    print(f"\n✅ 治理完成！所有纯净音频资源已成功落盘至: {RESOURCE_DIR}")
    print(f"  • 总脉冲响应 (.irs): {len(final_ir_items)} 款 (0 歌词、0 损坏、统一 .irs)")
    print(f"  • 耳机校准 (.vdc): {len(final_ddc_items)} 款")
    print(f"  • 可编程 DSP (.eel): {len(liveprog_items)} 款")
    print(f"  • 清单文件: {manifest_path} ({manifest_path.stat().st_size / 1024:.1f} KB)")


if __name__ == "__main__":
    if "--help" in sys.argv or "-h" in sys.argv:
        print("用法: clean_and_organize.py [--execute] [--allow-empty] [--force]")
        print("缺省 dry-run 预检；--execute 正式落盘。源目录取 toolchain "
              "vars.impulse_root。")
        print("--allow-empty 放行空源；--force 放行条目数低于上次 50% 的骤降。")
        raise SystemExit(0)
    _unknown = [a for a in sys.argv[1:]
                if a not in ("--execute", "--allow-empty", "--force")]
    if _unknown:
        print("ERROR: 未知参数 %s（--help 看用法）" % " ".join(_unknown))
        raise SystemExit(2)
    is_exec = "--execute" in sys.argv
    run_pipeline(dry_run=not is_exec,
                 allow_empty="--allow-empty" in sys.argv,
                 force="--force" in sys.argv)
