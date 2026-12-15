#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""preview_tk — MilkDrop 预设可视化测试器（Windows，零第三方依赖）。

业主 2026-12-16：「tools 下是否可以添加一个测试组件，使用 python 调用
projectm，选取一个预设文件夹，左边是预设分类、条目，右边是画面？
ui 不需要多么华丽，可以测试就行，用 py 原生的吧。」

## 技术选型

  * GUI：**tkinter**（Python 标准库）
  * 渲染：`auradsp_projectm_bridge.dll` 的 `create_ex` + `render_pixels`
  * 位图：**PPM (P6)** 字节流 → `tk.PhotoImage`，不引 PIL/NumPy

## 界面

    ┌──────────────────────────────────────────────────────────┐
    │ [目录] …\\assets\\milkdrop [分辨率▼] [截图] [◀] [▶] [⚙]   │
    ├──────────┬────────────┬────────────────────────────────┤
    │ 分类 (22)│ 预设 (5)   │      画面预览（可调分辨率）    │
    ├──────────┴────────────┴────────────────────────────────┤
    │ 01_flow/deep_currents  0.6ms/帧  峰值 145  近期 112 ✅   │
    └──────────────────────────────────────────────────────────┘

## 关键改进（2026-12-16 第二轮）

  1. **修「切换时列表选中态不同步」**：旧实现 `_sync_lists → _on_cat →
     _on_preset → _load` 会递归触发加载，覆盖刚设好的选中项，快速点击时
     状态错乱。现在加载与列表刷新完全解耦：`_select(path)` 只负责把列表
     滚动/高亮到目标，`_load(path)` 只负责渲染，二者不互相调用。
  2. **跳过过渡动画**：桥新增 `create_ex(..., no_transition=1)`，把
     projectM 的 soft cut 设 0、预设时长设极大——加载后约 0.1 秒即出画面
     （默认要等约 2 秒淡入）。快速逐个检查预设时省时明显。
  3. **截图**：`S` 或工具栏按钮，存 PNG（用标准库 zlib 手写，无 PIL）。
  4. **分辨率可调**：工具栏下拉切换 320×180 / 480×270 / 640×360 / 960×540。
  5. **CLI**：见下方 `--help`。

## CLI

    python tools/probes/milkdrop/preview_tk.py                  # 打开 GUI
    python tools/probes/milkdrop/preview_tk.py --scan           # 全量扫描所有分类
    python tools/probes/milkdrop/preview_tk.py --scan 01_flow   # 只扫一个分类
    python tools/probes/milkdrop/preview_tk.py --shot 01_flow/deep_currents
    python tools/probes/milkdrop/preview_tk.py --shot-all out/  # 全部截图
    python tools/probes/milkdrop/preview_tk.py --size 640x360 --scan

    --no-transition / --transition   是否跳过过渡（默认跳过）
    --seconds N                      扫描时每个预设渲染多少秒（默认 2.0）
    --threshold F                    判定「衰减」的亮度阈值（默认 0.5）

## 键盘

    空格 暂停/继续   ← → 上一个/下一个（跨分类）   r 重测   a 扫描本分类
    S 截图          1-4 切分辨率
"""
from __future__ import annotations

import argparse
import ctypes
import os
import pathlib
import statistics
import struct
import sys
import threading
import time
import tkinter as tk
import zlib
from tkinter import filedialog, messagebox, ttk

ROOT = pathlib.Path(__file__).resolve().parents[3]
DEFAULT_PRESET_ROOT = ROOT / "assets" / "milkdrop"

# 扫描判定
DECAY_WINDOW = 5
DECAY_THRESHOLD = 0.5

# 可选分辨率（w, h）
SIZES = [(320, 180), (480, 270), (640, 360), (960, 540)]
DEFAULT_SIZE_INDEX = 1


# ---------------------------------------------------------------------------
# PNG 写出（标准库 zlib，无 PIL）
# ---------------------------------------------------------------------------

def write_png(path: pathlib.Path, width: int, height: int,
              rgb: bytes) -> None:
    """把 RGB 字节写成 PNG。零第三方依赖。"""
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    raw = bytearray()
    stride = width * 3
    for y in range(height):
        raw.append(0)                      # filter type 0
        raw.extend(rgb[y * stride:(y + 1) * stride])
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2,
                                      0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(raw), 6))
    png += chunk(b"IEND", b"")
    path.write_bytes(png)


# ---------------------------------------------------------------------------
# projectM 桥封装
# ---------------------------------------------------------------------------

class ProjectMBridge:
    """最小封装：create_ex / load_preset / render_pixels / destroy。"""

    def __init__(self, width: int, height: int, no_transition: bool = True):
        dll_path, sdk_bin = self._locate()
        if not dll_path:
            raise RuntimeError(
                "找不到 auradsp_projectm_bridge.dll。\n"
                "请先构建：python tools/run.py build-windows")
        if sdk_bin:
            try:
                os.add_dll_directory(str(sdk_bin))
            except OSError:
                pass
        self._dll = ctypes.CDLL(str(dll_path))
        d = self._dll
        # create_ex 是本轮新增；旧 DLL 没有时回落 create
        if hasattr(d, "auradsp_projectm_create_ex"):
            d.auradsp_projectm_create_ex.restype = ctypes.c_void_p
            d.auradsp_projectm_create_ex.argtypes = [
                ctypes.c_int, ctypes.c_int, ctypes.c_float, ctypes.c_int]
            self._handle = d.auradsp_projectm_create_ex(
                width, height, 60.0, 1 if no_transition else 0)
        else:
            d.auradsp_projectm_create.restype = ctypes.c_void_p
            d.auradsp_projectm_create.argtypes = [ctypes.c_int, ctypes.c_int]
            self._handle = d.auradsp_projectm_create(width, height)
        if not self._handle:
            raise RuntimeError("projectm_create 返回 NULL")
        d.auradsp_projectm_load_preset.restype = ctypes.c_int
        d.auradsp_projectm_load_preset.argtypes = [ctypes.c_void_p,
                                                   ctypes.c_char_p]
        d.auradsp_projectm_render_pixels.restype = ctypes.c_int
        d.auradsp_projectm_render_pixels.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint8),
            ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int]
        d.auradsp_projectm_destroy.restype = ctypes.c_int
        d.auradsp_projectm_destroy.argtypes = [ctypes.c_void_p]
        self.w, self.h = width, height
        self._buf = (ctypes.c_uint8 * (width * height * 4))()

    @staticmethod
    def _locate() -> tuple[pathlib.Path | None, pathlib.Path | None]:
        try:
            sys.path.insert(0, str(ROOT / "tools" / "lib"))
            import toolchain  # noqa: PLC0415
            dll = toolchain.resolve_artifact("projectm_bridge")
            sdk = toolchain.resolve_artifact("projectm_sdk_bin")
            if dll:
                return pathlib.Path(dll), pathlib.Path(sdk) if sdk else None
        except Exception:  # noqa: BLE001
            pass
        cand = (ROOT / "build" / "projectm-bridge" / "Release"
                / "auradsp_projectm_bridge.dll")
        if cand.is_file():
            sdk = (ROOT / "build" / "projectm-sdk" / "windows-x64-msvc"
                   / "install" / "bin")
            return cand, sdk if sdk.is_dir() else None
        return None, None

    def load(self, path: pathlib.Path) -> int:
        return int(self._dll.auradsp_projectm_load_preset(
            self._handle, str(path).encode("utf-8")))

    def _render(self) -> bytes:
        self._dll.auradsp_projectm_render_pixels(
            self._handle, self._buf, self.w * 4, self.w, self.h, 0)
        return bytes(self._buf)

    def render_ppm(self) -> bytes:
        raw = self._render()
        rgb = bytearray(self.w * self.h * 3)
        rgb[0::3] = raw[0::4]
        rgb[1::3] = raw[1::4]
        rgb[2::3] = raw[2::4]
        header = f"P6\n{self.w} {self.h}\n255\n".encode("ascii")
        return header + bytes(rgb)

    def render_rgb(self) -> bytes:
        raw = self._render()
        rgb = bytearray(self.w * self.h * 3)
        rgb[0::3] = raw[0::4]
        rgb[1::3] = raw[1::4]
        rgb[2::3] = raw[2::4]
        return bytes(rgb)

    def brightness(self) -> float:
        raw = self._render()
        r = raw[0::4]
        return sum(r) / len(r) if r else 0.0

    def destroy(self):
        if self._handle:
            self._dll.auradsp_projectm_destroy(self._handle)
            self._handle = None


# ---------------------------------------------------------------------------
# 预设扫描
# ---------------------------------------------------------------------------

def scan_presets(root: pathlib.Path) -> dict[str, list[pathlib.Path]]:
    """返回 {分类名: [预设路径]}；分类即预设根下的子目录名。"""
    out: dict[str, list[pathlib.Path]] = {}
    if not root.is_dir():
        return out
    for child in sorted(root.iterdir()):
        if not child.is_dir():
            continue
        files = sorted(
            p for p in child.iterdir()
            if p.is_file() and p.suffix.lower() in (".milk", ".milkdrop"))
        if files:
            out[child.name] = files
    loose = sorted(
        p for p in root.iterdir()
        if p.is_file() and p.suffix.lower() in (".milk", ".milkdrop"))
    if loose:
        out["(根目录散文件)"] = loose
    return out


# ---------------------------------------------------------------------------
# 无 GUI 的扫描（CLI 与 GUI 共用）
# ---------------------------------------------------------------------------

def measure_preset(path: pathlib.Path, seconds: float,
                   threshold: float, size: tuple[int, int],
                   no_transition: bool) -> dict:
    """渲染一个预设 seconds 秒，返回峰值/尾值/判定。"""
    b = ProjectMBridge(size[0], size[1], no_transition=no_transition)
    try:
        rc = b.load(path)
        vals = []
        t0 = time.time()
        while time.time() - t0 < seconds:
            vals.append(b.brightness())
            time.sleep(0.08)
    finally:
        b.destroy()
    tail = statistics.median(vals[-DECAY_WINDOW:]) if vals else 0.0
    peak = max(vals) if vals else 0.0
    return {"name": path.stem, "category": path.parent.name, "rc": rc,
            "peak": peak, "tail": tail, "ok": tail >= threshold}


def screenshot(path: pathlib.Path, out: pathlib.Path,
               size: tuple[int, int], no_transition: bool,
               settle_s: float = 1.0) -> pathlib.Path:
    """加载一个预设，等 settle_s 秒后截一帧 PNG。"""
    b = ProjectMBridge(size[0], size[1], no_transition=no_transition)
    try:
        b.load(path)
        t0 = time.time()
        while time.time() - t0 < settle_s:
            b.brightness()
            time.sleep(0.05)
        rgb = b.render_rgb()
    finally:
        b.destroy()
    out.parent.mkdir(parents=True, exist_ok=True)
    write_png(out, size[0], size[1], rgb)
    return out


# ---------------------------------------------------------------------------
# GUI
# ---------------------------------------------------------------------------

class PreviewApp:
    def __init__(self, master: tk.Tk, no_transition: bool = True):
        self.master = master
        master.title("MilkDrop 预设测试器")
        master.geometry("1240x760")

        self.root_dir = DEFAULT_PRESET_ROOT
        self.groups: dict[str, list[pathlib.Path]] = {}
        self.current: pathlib.Path | None = None
        self.paused = False
        self.no_transition = no_transition
        self.size_index = DEFAULT_SIZE_INDEX
        self.bridge: ProjectMBridge | None = None
        self._tail: list[float] = []
        self._peak = 0.0
        self._frame_ms = 0.0

        self._build_ui()
        self._reload_presets()
        self._tick()

    @property
    def size(self) -> tuple[int, int]:
        return SIZES[self.size_index]

    # -- UI ------------------------------------------------------------
    def _build_ui(self):
        top = ttk.Frame(self.master, padding=(8, 6))
        top.pack(fill=tk.X)
        ttk.Button(top, text="目录…", command=self._pick_dir).pack(side=tk.LEFT)
        self.dir_label = ttk.Label(top, text=str(self.root_dir))
        self.dir_label.pack(side=tk.LEFT, padx=6)

        ttk.Button(top, text="▶", width=3, command=self._next) \
            .pack(side=tk.RIGHT)
        ttk.Button(top, text="◀", width=3, command=self._prev) \
            .pack(side=tk.RIGHT, padx=4)
        ttk.Button(top, text="截图", command=self._screenshot) \
            .pack(side=tk.RIGHT, padx=8)
        ttk.Button(top, text="扫描本分类", command=self._scan_category) \
            .pack(side=tk.RIGHT)

        self.size_var = tk.StringVar(
            value=f"{self.size[0]}x{self.size[1]}")
        size_box = ttk.Combobox(
            top, textvariable=self.size_var, width=10, state="readonly",
            values=[f"{w}x{h}" for w, h in SIZES])
        size_box.pack(side=tk.RIGHT, padx=8)
        size_box.bind("<<ComboboxSelected>>", self._on_size)
        ttk.Label(top, text="分辨率").pack(side=tk.RIGHT)

        body = ttk.Frame(self.master)
        body.pack(fill=tk.BOTH, expand=True, padx=8, pady=4)

        left = ttk.Frame(body)
        left.pack(side=tk.LEFT, fill=tk.Y)
        ttk.Label(left, text="分类").pack(anchor=tk.W)
        self.cat_list = tk.Listbox(left, width=22, exportselection=False)
        self.cat_list.pack(fill=tk.Y, expand=True)
        self.cat_list.bind("<<ListboxSelect>>", self._on_cat)

        mid = ttk.Frame(body)
        mid.pack(side=tk.LEFT, fill=tk.Y, padx=8)
        ttk.Label(mid, text="预设").pack(anchor=tk.W)
        self.preset_list = tk.Listbox(mid, width=30, exportselection=False)
        self.preset_list.pack(fill=tk.Y, expand=True)
        self.preset_list.bind("<<ListboxSelect>>", self._on_preset)

        right = ttk.Frame(body)
        right.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self.canvas = tk.Label(right, background="#101014")
        self.canvas.pack(fill=tk.BOTH, expand=True)

        self.status = ttk.Label(self.master, anchor=tk.W, padding=(8, 4))
        self.status.pack(fill=tk.X)

        self.master.bind("<space>", lambda _e: self._toggle_pause())
        self.master.bind("<Left>", lambda _e: self._prev())
        self.master.bind("<Right>", lambda _e: self._next())
        self.master.bind("r", lambda _e: self._remeasure())
        self.master.bind("a", lambda _e: self._scan_category())
        self.master.bind("s", lambda _e: self._screenshot())
        self.master.bind("S", lambda _e: self._screenshot())
        for i in range(len(SIZES)):
            self.master.bind(str(i + 1), lambda _e, k=i: self._set_size(k))

    # -- 目录与列表 ----------------------------------------------------
    def _pick_dir(self):
        chosen = filedialog.askdirectory(
            title="选择预设根目录（含分类子目录）",
            initialdir=str(self.root_dir))
        if chosen:
            self.root_dir = pathlib.Path(chosen)
            self.dir_label.config(text=str(self.root_dir))
            self._reload_presets()

    def _reload_presets(self):
        self.groups = scan_presets(self.root_dir)
        self.cat_list.delete(0, tk.END)
        for name, files in self.groups.items():
            self.cat_list.insert(tk.END, f"{name} ({len(files)})")
        if self.groups:
            self.cat_list.selection_set(0)
            self._show_category(first=True)

    def _cat_name(self) -> str | None:
        sel = self.cat_list.curselection()
        if not sel:
            return None
        return self.cat_list.get(sel[0]).rsplit(" (", 1)[0]

    def _show_category(self, first: bool):
        """只刷新预设列表；first=True 时加载该分类第一个预设。

        注意：**不再**从选中的预设反查分类（旧实现那样会递归加载，
        导致选中态被覆盖、快速点击时状态错乱）。
        """
        name = self._cat_name()
        self.preset_list.delete(0, tk.END)
        if name is None:
            return
        files = self.groups.get(name, [])
        for p in files:
            self.preset_list.insert(tk.END, p.stem)
        if not files:
            return
        if first:
            self.preset_list.selection_set(0)
            self.preset_list.see(0)
            self._load(files[0])
        else:
            # 保留已有选中（若还落在本分类内）
            if self.current in files:
                idx = files.index(self.current)
                self.preset_list.selection_set(idx)
                self.preset_list.see(idx)

    def _on_cat(self, _event):
        self._show_category(first=True)

    def _on_preset(self, _event):
        name = self._cat_name()
        sel = self.preset_list.curselection()
        if name is None or not sel:
            return
        files = self.groups.get(name, [])
        if 0 <= sel[0] < len(files):
            self._load(files[sel[0]])

    # -- 加载与选中（解耦） --------------------------------------------
    def _load(self, path: pathlib.Path):
        try:
            if self.bridge is None:
                self.bridge = ProjectMBridge(*self.size,
                                             no_transition=self.no_transition)
            rc = self.bridge.load(path)
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("加载失败", str(exc))
            return
        self.current = path
        self._tail.clear()
        self._peak = 0.0
        self.master.title(
            f"MilkDrop 预设测试器 — {path.parent.name}/{path.stem}"
            + ("" if rc == 0 else f"  (load rc={rc})"))

    def _select(self, path: pathlib.Path):
        """把两个列表滚动/高亮到 path（**不触发加载**）。"""
        for ci, (name, files) in enumerate(self.groups.items()):
            if path not in files:
                continue
            if self._cat_name() != name:
                self.cat_list.selection_clear(0, tk.END)
                self.cat_list.selection_set(ci)
                self.cat_list.see(ci)
                self._show_category(first=False)
            idx = files.index(path)
            self.preset_list.selection_clear(0, tk.END)
            self.preset_list.selection_set(idx)
            self.preset_list.see(idx)
            self.preset_list.activate(idx)
            return

    def _flat(self) -> list[pathlib.Path]:
        out: list[pathlib.Path] = []
        for files in self.groups.values():
            out.extend(files)
        return out

    def _step(self, delta: int):
        files = self._flat()
        if not files:
            return
        if self.current not in files:
            target = files[0]
        else:
            i = files.index(self.current)
            target = files[(i + delta) % len(files)]
        self._load(target)
        self._select(target)

    def _prev(self):
        self._step(-1)

    def _next(self):
        self._step(1)

    def _toggle_pause(self):
        self.paused = not self.paused

    # -- 分辨率与截图 --------------------------------------------------
    def _on_size(self, _event):
        label = self.size_var.get()
        for i, (w, h) in enumerate(SIZES):
            if f"{w}x{h}" == label:
                self._set_size(i)
                return

    def _set_size(self, index: int):
        if index == self.size_index:
            return
        self.size_index = index
        self.size_var.set(f"{self.size[0]}x{self.size[1]}")
        if self.bridge is not None:
            self.bridge.destroy()
            self.bridge = None
        self._load(self.current) if self.current else None

    def _screenshot(self):
        if self.current is None or self.bridge is None:
            return
        out = (ROOT / "tools" / "logs" / "shots"
               / f"{self.current.parent.name}__{self.current.stem}.png")
        try:
            rgb = self.bridge.render_rgb()
            out.parent.mkdir(parents=True, exist_ok=True)
            write_png(out, self.bridge.w, self.bridge.h, rgb)
            self.status.config(text=f"已截图 → {out}")
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("截图失败", str(exc))

    # -- 渲染循环 ------------------------------------------------------
    def _tick(self):
        if not self.paused and self.bridge is not None:
            t0 = time.perf_counter()
            ppm = self.bridge.render_ppm()
            self._frame_ms = (time.perf_counter() - t0) * 1000.0
            try:
                img = tk.PhotoImage(data=ppm, format="PPM")
                self.canvas.configure(image=img)
                self.canvas.image = img
            except tk.TclError:
                pass
            b = self.bridge.brightness()
            self._peak = max(self._peak, b)
            self._tail.append(b)
            if len(self._tail) > DECAY_WINDOW:
                self._tail.pop(0)
            self._update_status()
        self.master.after(30, self._tick)

    def _update_status(self):
        if self.current is None:
            self.status.config(text="未选择预设")
            return
        tail = statistics.median(self._tail) if self._tail else 0.0
        verdict = "✅ 稳定" if tail >= DECAY_THRESHOLD else "❌ 衰减到黑"
        self.status.config(
            text=f"{self.current.parent.name}/{self.current.stem}   "
                 f"{self.bridge.w}x{self.bridge.h}   "
                 f"{self._frame_ms:.0f}ms/帧   峰值 {self._peak:.0f}   "
                 f"近期 {tail:.1f}   {verdict}")

    def _remeasure(self):
        self._tail.clear()
        self._peak = 0.0

    # -- 全量扫描 ------------------------------------------------------
    def _scan_category(self):
        name = self._cat_name()
        if name is None:
            return
        files = self.groups.get(name, [])
        if not files:
            return

        def work():
            rows, bad = [], []
            for p in files:
                r = measure_preset(p, 4.0, DECAY_THRESHOLD, (200, 120),
                                   self.no_transition)
                tag = "OK" if r["ok"] else "DECAY"
                if not r["ok"]:
                    bad.append(r["name"])
                rows.append(f"  {r['name']:<26} rc={r['rc']} "
                            f"峰 {r['peak']:5.1f} 尾 {r['tail']:5.1f}  {tag}")
            text = (f"分类 {name}：{len(files)} 个预设，衰减 {len(bad)} 个\n"
                    + "\n".join(rows))
            log_dir = ROOT / "tools" / "logs"
            log_dir.mkdir(parents=True, exist_ok=True)
            log = log_dir / f"milkdrop-audit-{int(time.time())}.txt"
            log.write_text(text, encoding="utf-8")
            self.master.after(0, lambda: messagebox.showinfo(
                "扫描完成",
                f"{len(files)} 个预设，衰减 {len(bad)} 个\n\n"
                f"{text[:800]}\n\n完整报告：{log}"))

        threading.Thread(target=work, daemon=True).start()
        self.status.config(text=f"正在扫描 {name}…（{len(files)} 个预设）")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

def _parse_size(text: str) -> tuple[int, int]:
    try:
        w, h = text.lower().split("x")
        return int(w), int(h)
    except Exception:  # noqa: BLE001
        raise SystemExit(f"分辨率格式应为 WxH，收到 {text!r}")


def cli(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(
        description="MilkDrop 预设测试器（GUI + CLI）")
    ap.add_argument("--root", default=str(DEFAULT_PRESET_ROOT),
                    help="预设根目录（含分类子目录）")
    ap.add_argument("--scan", nargs="?", const="*", metavar="CATEGORY",
                    help="无 GUI 全量扫描（默认所有分类；可指定一个分类）")
    ap.add_argument("--shot", metavar="CAT/NAME",
                    help="截取一个预设的 PNG（分类/预设名）")
    ap.add_argument("--shot-all", metavar="OUTDIR",
                    help="把全部预设各截一帧到目录")
    ap.add_argument("--size", type=_parse_size, default=(480, 270),
                    help="渲染分辨率，如 640x360")
    ap.add_argument("--seconds", type=float, default=2.0,
                    help="扫描时每个预设渲染秒数")
    ap.add_argument("--threshold", type=float, default=DECAY_THRESHOLD,
                    help="判定衰减的亮度阈值")
    tgroup = ap.add_mutually_exclusive_group()
    tgroup.add_argument("--no-transition", dest="no_transition",
                        action="store_true", default=True,
                        help="跳过过渡动画（默认）")
    tgroup.add_argument("--transition", dest="no_transition",
                        action="store_false", help="保留过渡动画")
    args = ap.parse_args(argv)

    root = pathlib.Path(args.root)
    groups = scan_presets(root)
    if not groups:
        print(f"没有找到预设：{root}")
        return 1

    # --shot
    if args.shot:
        cat, _, name = args.shot.replace("\\", "/").partition("/")
        files = groups.get(cat, [])
        hit = next((p for p in files if p.stem == name), None)
        if hit is None:
            print(f"找不到预设 {args.shot}")
            return 1
        out = ROOT / "tools" / "logs" / "shots" / f"{cat}__{name}.png"
        screenshot(hit, out, args.size, args.no_transition)
        print(f"截图 → {out}")
        return 0

    # --shot-all
    if args.shot_all:
        outdir = pathlib.Path(args.shot_all)
        n = 0
        for cat, files in groups.items():
            for p in files:
                screenshot(p, outdir / cat / f"{p.stem}.png",
                           args.size, args.no_transition)
                n += 1
        print(f"已截图 {n} 个 → {outdir}")
        return 0

    # --scan
    if args.scan:
        cats = list(groups) if args.scan == "*" else [args.scan]
        total_bad = 0
        lines = []
        for cat in cats:
            files = groups.get(cat)
            if not files:
                print(f"分类不存在：{cat}")
                continue
            print(f"\n=== {cat} ({len(files)}) ===")
            for p in files:
                r = measure_preset(p, args.seconds, args.threshold,
                                   args.size, args.no_transition)
                tag = "OK" if r["ok"] else "DECAY"
                if not r["ok"]:
                    total_bad += 1
                line = (f"  {r['name']:<26} rc={r['rc']} 峰 {r['peak']:5.1f} "
                        f"尾 {r['tail']:5.1f}  {tag}")
                print(line)
                lines.append(f"{cat}/{line.strip()}")
        log_dir = ROOT / "tools" / "logs"
        log_dir.mkdir(parents=True, exist_ok=True)
        log = log_dir / f"milkdrop-cli-scan-{int(time.time())}.txt"
        log.write_text("\n".join(lines) + "\n", encoding="utf-8")
        n_all = sum(len(groups.get(c, [])) for c in cats)
        print(f"\n扫描 {n_all} 个，衰减 {total_bad} 个；报告 {log}")
        return 1 if total_bad else 0

    # GUI
    if os.name != "nt":
        print("SKIP: GUI 仅 Windows（桥使用 WGL 上下文）")
        return 0
    win = tk.Tk()
    PreviewApp(win, no_transition=args.no_transition)
    win.mainloop()
    return 0


def main() -> int:
    return cli(sys.argv[1:])


if __name__ == "__main__":
    sys.exit(main())
