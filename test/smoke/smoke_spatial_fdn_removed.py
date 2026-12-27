#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_spatial_fdn_removed.py — WP1 旧 spatial FDN 退役验收。

背景（工程文档 D6 / §4.2）：
  - `spatial.fdn` / `spatial.late` 的晚期混响职责已由 MC 混响接管；
  - UI/语义移除这两个开关，但引擎保留 deprecated 写别名至少一个发布周期，
    否则旧会话/旧 AIDL 配置会在加载时整段失败；
  - UI 不再读回这两个 id，避免“设置页没有、回读却把它改回去”。

覆盖：
  1. 别名迁移语义：fdn=1 且混响关闭 → preset 5；已开预设不受影响；
     late 仅在 freeverb.wet 仍为默认 0.35 时迁移到 wet。
  2. 越界/NaN 仍按参数表拒绝，不能污染状态。
  3. 源码不变式：Dart UI 不再出现这两个 id/字段，ARB 不再有对应文案。
  4. 引擎仍注册两个 id（旧配置可写），但只作为写别名存在。

范围修正（2026-11-17，r44 收口后 user 指令彻查本门禁长红）：
  §3 的全仓 token 扫描曾误伤 `lib/engine/apo_param_index.dart`——该文件
  由 tools/gen/gen_apo_param_layout.py 自 engine_param_table.h 生成，是 APO
  参数块 ABI 的 Dart 镜像（槽位与 C 侧 ApoParamIndex.h 逐项同序），
  必须包含这两个 deprecated 别名，旧会话在 sysapo 模式下才能经参数块
  写达引擎迁移别名；它不是 UI、也不做回读（发布者仅写镜像）。此前多轮
  收口记「既存观察项」的红即此误伤。现口径：扫描排除该生成文件，改以
  正向 ABI 断言守住它（Dart 序号表与 C 表全序相等，含两别名同槽）。
"""
import ctypes
import math
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()

SR = 48000.0
BLOCK = 512
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
    sys.exit(2)

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
dll.auradsp_get_latency_ms.restype = ctypes.c_double
dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
dll.auradsp_last_error.restype = ctypes.c_char_p
dll.auradsp_last_error.argtypes = [ctypes.c_void_p]


def i32(v):
    return ctypes.c_int32(v)


def f32(v):
    return ctypes.c_float(v)


class Engine:
    def __init__(self):
        self.h = dll.auradsp_create(SR, BLOCK)
        assert self.h, "auradsp_create failed"

    def close(self):
        if self.h:
            dll.auradsp_destroy(self.h)
            self.h = None

    def set_i(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(i32(v)), 4)

    def set_f(self, pid, v):
        return dll.auradsp_set_param(self.h, pid.encode(), ctypes.byref(f32(v)), 4)

    def get_i(self, pid):
        v = i32(0)
        rc = dll.auradsp_get_param(self.h, pid.encode(), ctypes.byref(v), 4)
        if rc != 0:
            raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
        return rc, v.value

    def get_f(self, pid):
        v = f32(0)
        rc = dll.auradsp_get_param(self.h, pid.encode(), ctypes.byref(v), 4)
        if rc != 0:
            raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
        return rc, v.value

    def last_error(self):
        p = dll.auradsp_last_error(self.h)
        return p.decode("utf-8", "replace") if p else ""


OFF_LIST = [
    ("limiter.enable", 0), ("gate.enable", 0), ("filter.enable", 0),
    ("shelf.enable", 0), ("dyneq.enable", 0), ("tube.enable", 0),
    ("exciter.enable", 0), ("loudness.enable", 0), ("haas.enable", 0),
    ("spatial.enable", 0), ("spatial.binaural", 0),
    ("bassmono.enable", 0), ("bass.enable", 0),
    ("convolver.enable", 0), ("ddc.enable", 0), ("liveprog.enable", 0),
    ("arbmag.enable", 0), ("comp.enable", 0), ("eq.enable", 0),
    ("crossfeed.enable", 0), ("reverb.preset", -1),
]


def new_engine(ch=8, mode=1):
    e = Engine()
    for k, v in OFF_LIST:
        assert e.set_i(k, v) == 0, k
    assert e.set_i("channels.count", ch) == 0
    assert e.set_i("channels.mode", mode) == 0
    return e


# ---------------------------------------------------------------------------
# 1. spatial.fdn 写别名
# ---------------------------------------------------------------------------
print("=== [1] spatial.fdn 写别名 ===")
e = new_engine(8, 1)
check("discrete 8ch preset=-1 -> engine -1", e.get_i("reverb.engine") == (0, -1))
check("spatial.fdn default readback 0", e.get_i("spatial.fdn") == (0, 0))

rc = e.set_i("spatial.fdn", 1)
check("fdn=1 accepted (deprecated alias)", rc == 0, "rc=%d err=%s" % (rc, e.last_error()))
check("fdn=1 while reverb off migrates to preset 5",
      e.get_i("reverb.preset") == (0, 5), str(e.get_i("reverb.preset")))
check("fdn=1 opens MC FDN on discrete path",
      e.get_i("reverb.engine") == (0, 1) and abs(dll.auradsp_get_latency_ms(e.h)) < 0.01,
      "kind=%r lat=%.2f" % (e.get_i("reverb.engine"), dll.auradsp_get_latency_ms(e.h)))

check("fdn=0 does not turn reverb off",
      e.set_i("spatial.fdn", 0) == 0 and e.get_i("reverb.preset") == (0, 5),
      str(e.get_i("reverb.preset")))

# 已经开着别的预设：fdn 只记录开关，不改用户选择
assert e.set_i("reverb.preset", 3) == 0
check("fdn=1 keeps existing preset 3",
      e.set_i("spatial.fdn", 1) == 0 and e.get_i("reverb.preset") == (0, 3),
      str(e.get_i("reverb.preset")))

# matrix 路径同样迁移到 vendor preset 5
e2 = new_engine(2, 0)
assert e2.set_i("reverb.preset", -1) == 0
base = dll.auradsp_get_latency_ms(e2.h)
check("fdn=1 on matrix path migrates to vendor preset 5",
      e2.set_i("spatial.fdn", 1) == 0 and e2.get_i("reverb.preset") == (0, 5) and
      e2.get_i("reverb.engine") == (0, 0),
      "preset=%r kind=%r" % (e2.get_i("reverb.preset"), e2.get_i("reverb.engine")))
check("fdn=1 on matrix path enables vendor (+30ms)",
      abs(dll.auradsp_get_latency_ms(e2.h) - base - 30.0) < 0.01,
      "lat=%.2f" % dll.auradsp_get_latency_ms(e2.h))

# ---------------------------------------------------------------------------
# 2. spatial.late 写别名
# ---------------------------------------------------------------------------
print("=== [2] spatial.late 写别名 ===")
e3 = new_engine(8, 1)
check("freeverb.wet default 0.35", abs(e3.get_f("freeverb.wet")[1] - 0.35) < 1e-6,
      str(e3.get_f("freeverb.wet")))
rc = e3.set_f("spatial.late", 0.7)
check("late=0.7 accepted", rc == 0, "rc=%d err=%s" % (rc, e3.last_error()))
check("late migrates into freeverb.wet when wet is default",
      abs(e3.get_f("freeverb.wet")[1] - 0.7) < 1e-6,
      str(e3.get_f("freeverb.wet")))
check("late readback still works for old configs",
      abs(e3.get_f("spatial.late")[1] - 0.7) < 1e-6)

# 用户已调过 wet：late 不得覆盖
assert e3.set_f("freeverb.wet", 0.4) == 0
assert e3.set_f("spatial.late", 0.2) == 0
check("late does not overwrite user-adjusted wet",
      abs(e3.get_f("freeverb.wet")[1] - 0.4) < 1e-6,
      str(e3.get_f("freeverb.wet")))

# 恢复默认 wet 后，下一次 late 写入仍可迁移
assert e3.set_f("freeverb.wet", 0.35) == 0
assert e3.set_f("spatial.late", 0.9) == 0
check("late migrates again after wet reset to default",
      abs(e3.get_f("freeverb.wet")[1] - 0.9) < 1e-6,
      str(e3.get_f("freeverb.wet")))

before = e3.get_f("freeverb.wet")[1]
rc = e3.set_f("spatial.late", float("nan"))
check("late NaN rejected", rc != 0, "rc=%d" % rc)
check("late NaN does not pollute wet",
      e3.get_f("freeverb.wet")[1] == before,
      "wet=%r" % (e3.get_f("freeverb.wet")[1],))
# 越界仍按 0..1 钳位（旧配置里的 >1 不应把 wet 推出界）
assert e3.set_f("freeverb.wet", 0.35) == 0
assert e3.set_f("spatial.late", 9.0) == 0
check("late 9.0 clamps to 1.0",
      abs(e3.get_f("spatial.late")[1] - 1.0) < 1e-6 and
      abs(e3.get_f("freeverb.wet")[1] - 1.0) < 1e-6,
      "late=%r wet=%r" % (e3.get_f("spatial.late")[1], e3.get_f("freeverb.wet")[1]))

# ---------------------------------------------------------------------------
# 3. UI/ARB 源码不变式：UI 不再出现旧开关
# ---------------------------------------------------------------------------
print("=== [3] UI/ARB 源码不变式 ===")
lib_dir = os.path.join(ROOT, "app", "auradsp_app", "lib")
arb_files = [
    os.path.join(lib_dir, "l10n", "app_zh.arb"),
    os.path.join(lib_dir, "l10n", "app_en.arb"),
    os.path.join(lib_dir, "l10n", "app_ja.arb"),
]

dart_hits = []
dart_scanned = 0
# 生成文件豁免（见文件头范围修正）：APO 参数块 ABI 镜像，必须含
# deprecated 别名以便旧会话经参数块写达迁移别名；其正确性由下方
# Dart↔C 全序相等断言正向守住，不走本 UI token 扫描。
ABI_INDEX_DART = os.path.join(lib_dir, "engine", "apo_param_index.dart")
import re as _re
# 2026-12-19：按整词匹配。旧子串判定把 Phase 1b/1c 新增的 spatial.late_send
# （Dart 标识 spatialLateSend）误判成已退役的 spatial.late / spatialLate，
# 本门禁自 c9e1ba62 起在 HEAD 上恒红。
_DEAD_TOKEN_RES = [
    ("spatialFdn", _re.compile(r"\bspatialFdn\b")),
    ("spatialLate", _re.compile(r"\bspatialLate\b")),
    ("spatial.fdn", _re.compile(r"spatial\.fdn\b")),
    ("spatial.late", _re.compile(r"spatial\.late\b")),
]


def dead_token_hits(text):
    """返回 text 中命中的已退役 token 名列表（整词匹配）。"""
    return [name for name, rx in _DEAD_TOKEN_RES if rx.search(text)]


# 反向自检：判别器必须认得出真违规、且不被同名前缀的新参数误触发。
check("反向自检：spatialLateSend / spatial.late_send 不算违规",
      dead_token_hits("x = spatialLateSend; id = 'spatial.late_send';") == [],
      repr(dead_token_hits("x = spatialLateSend; id = 'spatial.late_send';")))
check("反向自检：spatialLate / 'spatial.late' 判为违规",
      dead_token_hits("a = spatialLate; b = 'spatial.late';") ==
      ["spatialLate", "spatial.late"])
for root, _dirs, files in os.walk(lib_dir):
    for name in files:
        if not name.endswith(".dart"):
            continue
        path = os.path.join(root, name)
        if os.path.abspath(path) == os.path.abspath(ABI_INDEX_DART):
            continue
        dart_scanned += 1
        text = open(path, encoding="utf-8", errors="replace").read()
        for token in dead_token_hits(text):
            dart_hits.append("%s: %s" % (os.path.relpath(path, ROOT), token))
check("Dart 扫描面非空（扫 0 文件不得 PASS）", dart_scanned >= 50,
      "共 %d 个" % dart_scanned)
check("Dart UI has no spatialFdn/spatialLate identifiers", not dart_hits,
      "; ".join(dart_hits[:8]))

# 正向 ABI 断言：豁免文件的存在理由本身受检——生成横幅在、且 Dart
# 序号表与 C 侧 kApoNumParamIds 全序相等（两别名必然同槽在册）。
import re as _re
dart_idx_text = open(ABI_INDEX_DART, encoding="utf-8").read()
check("apo_param_index.dart is the generated ABI mirror",
      dart_idx_text.startswith("// GENERATED by tools/gen/gen_apo_param_layout.py"))
_m = _re.search(r"kApoNumParamIndex\s*=\s*\{(.*?)\};", dart_idx_text, _re.S)
_pairs = _re.findall(r"'([^']+)':\s*(\d+)", _m.group(1)) if _m else []
dart_ids = [k for k, _v in sorted(_pairs, key=lambda kv: int(kv[1]))]
c_idx_path = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "03_system_apo",
    "ApoParamIndex.h")
c_idx_text = open(c_idx_path, encoding="utf-8").read()
_mc = _re.search(r"kApoNumParamIds\[[^\]]*\]\s*=\s*\{(.*?)\};", c_idx_text, _re.S)
c_ids = _re.findall(r'"([^"]+)"', _mc.group(1)) if _mc else []
active_c_ids = [cid for cid in c_ids if not cid.startswith("__retired_")]
check("APO param index Dart==C active sequence (ABI)",
      bool(dart_ids) and dart_ids == active_c_ids,
      "dart=%d c_active=%d c_total=%d" % (len(dart_ids), len(active_c_ids), len(c_ids)))
dart_slots = {k: int(v) for k, v in _pairs}
c_slots = {cid: i for i, cid in enumerate(c_ids)}
check("deprecated aliases pinned at same slots both sides",
      "spatial.fdn" in dart_slots and "spatial.late" in dart_slots and
      dart_slots["spatial.fdn"] == c_slots.get("spatial.fdn") and
      dart_slots["spatial.late"] == c_slots.get("spatial.late"))
# 全量绝对槽位比对（RV27-D-05）：上面的 active 序列相等过滤掉了
# retired 槽，retired 移位导致其余 active id 绝对槽号漂移时序列仍
# 相等、只有 2 个别名被钉住。Dart _pairs 现成带槽号，逐个与 C 侧
# 绝对下标（含 retired 占位）比对，消除对 smoke_apo_param_layout
# 生成器 --check 的异处依赖；槽号重复/越界同样判红。
_slot_mismatch = [
    "%s dart=%d c=%s" % (k, v, c_slots.get(k))
    for k, v in sorted(dart_slots.items()) if c_slots.get(k) != v]
check("APO param index Dart slots == C absolute slots (full)",
      bool(dart_slots) and not _slot_mismatch
      and len(set(dart_slots.values())) == len(dart_slots)
      and max(dart_slots.values()) < len(c_ids),
      "; ".join(_slot_mismatch[:8])
      or "dart=%d c_total=%d" % (len(dart_slots), len(c_ids)))

arb_hits = []
for path in arb_files:
    check("ARB 文件存在: %s" % os.path.basename(path), os.path.isfile(path), path)
    text = open(path, encoding="utf-8", errors="replace").read()
    for token in ('"spatialFdn"', '"spatialFdnInfo"',
                  '"spatialLate"', '"spatialLateInfo"'):
        if token in text:
            arb_hits.append("%s: %s" % (os.path.basename(path), token))
check("zh/en/ja ARB no spatialFdn/spatialLate keys", not arb_hits,
      "; ".join(arb_hits))

reverb_card = os.path.join(lib_dir, "features", "effects", "reverb_card.dart")
audio_isolate = os.path.join(lib_dir, "engine", "audio_isolate.dart")
check("reverb_card.dart 存在（缺失不得跳过断言）", os.path.isfile(reverb_card))
if os.path.isfile(reverb_card):
    card = open(reverb_card, encoding="utf-8").read()
    check("reverb card uses curated preset table", "kReverbCuratedPresets" in card)
    check("reverb card shows engine badge", "reverbEngine" in card)
    check("reverb card no longer claims FL/FR-only", "flfrOnlyHint" not in card)
check("audio_isolate.dart 存在（缺失不得跳过断言）", os.path.isfile(audio_isolate))
if os.path.isfile(audio_isolate):
    iso = open(audio_isolate, encoding="utf-8", errors="replace").read()
    iso_hits = dead_token_hits(iso)
    check("audio isolate no longer reads back spatial fdn/late",
          not iso_hits, "; ".join(iso_hits))

# 引擎仍注册两个 deprecated 写别名（否则旧会话加载直接报错）
e4 = new_engine(8, 1)
check("engine still registers spatial.fdn", e4.get_i("spatial.fdn")[0] == 0)
check("engine still registers spatial.late", e4.get_f("spatial.late")[0] == 0)
check("engine still accepts spatial.fdn write", e4.set_i("spatial.fdn", 0) == 0)
check("engine still accepts spatial.late write", e4.set_f("spatial.late", 0.25) == 0)

for x in (e, e2, e3, e4):
    x.close()

print()
if FAIL:
    print("SPATIAL FDN REMOVED FAILURES:", FAIL)
    sys.exit(1)
print("spatial_fdn_removed: all checks passed")
