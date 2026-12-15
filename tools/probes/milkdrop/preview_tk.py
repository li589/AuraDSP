#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""preview_tk — MilkDrop 预设可视化测试器（Windows，零第三方依赖）。

业主 2026-12-16：「鉴于 MilkDrop 文件实在太多，tools 下是否可以添加一个
测试组件，使用 python 调用 projectm，选取一个预设文件夹，左边是预设分类、
条目，右边是画面？ui 不需要多么华丽，可以测试就行，用 py 原生的吧。」

## 技术选型

  * GUI：**tkinter**（Python 标准库）
  * 渲染：复用 `auradsp_projectm_bridge.dll` 的 `render_pixels`
    （与 `smoke_milkdrop_render.py` 同一条路径，已验证）
  * 位图显示：**PPM (P6) 字节流** → `tk.PhotoImage(data=...)`。
    tkinter 原生支持 PPM，不需要 PIL/NumPy。性能约 15~25ms/帧。

## 布局

    ┌──────────────────────────────────────────────────┐
    │ [选择目录] …\\assets\\milkdrop      [◀] [▶] [重测] │
    ├──────────┬──────────┬───────────────────────────┤
    │ 分类     │ 预设     │  画面预览（默认 480x270）  │
    ├──────────┴──────────┴───────────────────────────┤
    │ 状态：分类/预设  62ms/帧  峰 118  尾 51  ✅稳定   │
    └──────────────────────────────────────────────────┘

## 最有价值的按钮：全量扫描

逐个渲染 4 秒并把「末 5 帧中位数」与阈值比较——这正是
`audit_all_decay.py` 的判据，但以 GUI 呈现。业主打开工具就能一眼看出
哪些预设会衰减成黑屏，不必等 App。

## 键盘

    空格     暂停/继续
    ◀ ▶      上一个/下一个预设（同分类内）
    r        重测当前预设的衰减
    a        全量扫描当前分类
"""
from __future__ import annotations

import ctypes
import os
import pathlib
import statistics
import sys
import threading
import time
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

ROOT = pathlib.Path(__file__).resolve().parents[3]

# 默认预设根（与 App 的开发源一致）
DEFAULT_PRESET_ROOT = ROOT / "assets" / "milkdrop"

# 衰减判定：跑 4 秒，取末 5 帧亮度的中位数；低于该值判「衰减到黑」
DECAY_SECONDS = 4.0
DECAY_WINDOW = 5
DECAY_THRESHOLD = 0.5

PREVIEW_W, PREVIEW_H = 480, 270


# ---------------------------------------------------------------------------
# projectM 桥封装
# ---------------------------------------------------------------------------

class ProjectMBridge:
    """最小封装：create / load_preset / render_pixels / destroy。"""

    def __init__(self, width: int, height: int):
        dll_path, sdk_bin = self._locate()
        if not dll_path:
            raise RuntimeError(
                "找不到 auradsp_projectm_bridge.dll。\n"
                "请先构建：python tools/run.py build-windows\n"
                "或在 toolchain.json 的 artifacts 段登记路径。")
        if sdk_bin:
            try:
                os.add_dll_directory(str(sdk_bin))
            except OSError:
                pass
        self._dll = ctypes.CDLL(str(dll_path))
        d = self._dll
        d.auradsp_projectm_create.restype = ctypes.c_void_p
        d.auradsp_projectm_create.argtypes = [ctypes.c_int, ctypes.c_int]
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
        self._handle = d.auradsp_projectm_create(width, height)
        if not self._handle:
            raise RuntimeError("projectm_create 返回 NULL（GL 上下文创建失败）")

    @staticmethod
    def _locate() -> tuple[pathlib.Path | None, pathlib.Path | None]:
        """优先 toolchain.json 的 artifacts 段，其次已知构建输出。"""
        try:
            sys.path.insert(0, str(ROOT / "tools" / "lib"))
            import toolchain  # noqa: PLC0415
            dll = toolchain.resolve_artifact("projectm_bridge")
            sdk = toolchain.resolve_artifact("projectm_sdk_bin")
            if dll:
                return pathlib.Path(dll), pathlib.Path(sdk) if sdk else None
        except Exception:  # noqa: BLE001
            pass
        for cand in (ROOT / "build" / "projectm-bridge" / "Release"
                     / "auradsp_projectm_bridge.dll",):
            if cand.is_file():
                sdk = ROOT / "build" / "projectm-sdk" / "windows-x64-msvc" \
                    / "install" / "bin"
                return cand, sdk if sdk.is_dir() else None
        return None, None

    def load(self, path: pathlib.Path) -> int:
        return int(self._dll.auradsp_projectm_load_preset(
            self._handle, str(path).encode("utf-8")))

    def render_ppm(self) -> bytes:
        """渲染一帧并返回 PPM(P6) 字节流（tkinter 原生可显示）。"""
        self._dll.auradsp_projectm_render_pixels(
            self._handle, self._buf, self.w * 4, self.w, self.h, 0)
        raw = bytes(self._buf)
        # RGBA -> RGB（去 alpha）
        rgb = bytearray(self.w * self.h * 3)
        rgb[0::3] = raw[0::4]
        rgb[1::3] = raw[1::4]
        rgb[2::3] = raw[2::4]
        header = f"P6\n{self.w} {self.h}\n255\n".encode("ascii")
        return header + bytes(rgb)

    def brightness(self) -> float:
        """当前帧的平均亮度（0~255，只用 R 通道，够用且快）。"""
        raw = bytes(self._buf)
        r = raw[0::4]
        return sum(r) / len(r) if r else 0.0

    def destroy(self):
        if self._handle:
            self._dll.auradsp_projectm_destroy(self._handle)
            self._handle = None


# ---------------------------------------------------------------------------
# 预设扫描（与 App 的 MilkdropRoots 同口径：≤2 级目录）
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
    # 根下的散文件归入「Common」
    loose = sorted(
        p for p in root.iterdir()
        if p.is_file() and p.suffix.lower() in (".milk", ".milkdrop"))
    if loose:
        out["(根目录散文件)"] = loose
    return out


# ---------------------------------------------------------------------------
# GUI
# ---------------------------------------------------------------------------

class PreviewApp:
    def __init__(self, master: tk.Tk):
        self.master = master
        master.title("MilkDrop 预设测试器")
        master.geometry("1180x720")

        self.root_dir = DEFAULT_PRESET_ROOT
        self.groups: dict[str, list[pathlib.Path]] = {}
        self.current: pathlib.Path | None = None
        self.paused = False
        self.bridge: ProjectMBridge | None = None
        self._buffer = bytearray()
        self._tail: list[float] = []
        self._peak = 0.0
        self._frame_ms = 0.0

        self._build_ui()
        self._reload_presets()
        self._tick()

    # -- UI ------------------------------------------------------------
    def _build_ui(self):
        top = ttk.Frame(self.master, padding=(8, 6))
        top.pack(fill=tk.X)
        ttk.Button(top, text="选择目录…", command=self._pick_dir) \
            .pack(side=tk.LEFT)
        self.dir_label = ttk.Label(top, text=str(self.root_dir))
        self.dir_label.pack(side=tk.LEFT, padx=8)
        ttk.Button(top, text="▶", width=3,
                   command=self._next).pack(side=tk.RIGHT)
        ttk.Button(top, text="◀", width=3,
                   command=self._prev).pack(side=tk.RIGHT, padx=4)
        ttk.Button(top, text="重测", command=self._remeasure) \
            .pack(side=tk.RIGHT, padx=8)
        ttk.Button(top, text="全量扫描本分类",
                   command=self._scan_category).pack(side=tk.RIGHT)

        body = ttk.Frame(self.master)
        body.pack(fill=tk.BOTH, expand=True, padx=8, pady=4)

        left = ttk.Frame(body)
        left.pack(side=tk.LEFT, fill=tk.Y)
        ttk.Label(left, text="分类").pack(anchor=tk.W)
        self.cat_list = tk.Listbox(left, width=22, exportselection=False)
        self.cat_list.pack(fill=tk.Y, expand=True)
        self.cat_list.bind("<<ListboxSelect>>", self._on_cat)

        mid = ttk.Frame(body)
        mid.pack(side=tk.LEFT, fill=tk.Y, padx=(8, 8))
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

    # -- 数据 ----------------------------------------------------------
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
        for name in self.groups:
            self.cat_list.insert(tk.END, f"{name} ({len(self.groups[name])})")
        if self.groups:
            self.cat_list.selection_set(0)
            self._on_cat(None)

    def _cat_name(self) -> str | None:
        sel = self.cat_list.curselection()
        if not sel:
            return None
        text = self.cat_list.get(sel[0])
        return text.rsplit(" (", 1)[0]

    def _on_cat(self, _event):
        name = self._cat_name()
        self.preset_list.delete(0, tk.END)
        if name is None:
            return
        for p in self.groups.get(name, []):
            self.preset_list.insert(tk.END, p.stem)
        if self.groups.get(name):
            self.preset_list.selection_set(0)
            self._on_preset(None)

    def _on_preset(self, _event):
        name = self._cat_name()
        sel = self.preset_list.curselection()
        if name is None or not sel:
            return
        files = self.groups.get(name, [])
        if 0 <= sel[0] < len(files):
            self._load(files[sel[0]])

    def _load(self, path: pathlib.Path):
        try:
            if self.bridge is None:
                self.bridge = ProjectMBridge(PREVIEW_W, PREVIEW_H)
            # 每次加载用全新实例，避免上一个预设立场残留
            self.bridge.destroy()
            self.bridge = ProjectMBridge(PREVIEW_W, PREVIEW_H)
            rc = self.bridge.load(path)
        except Exception as exc:  # noqa: BLE001
            messagebox.showerror("加载失败", str(exc))
            return
        self.current = path
        self._tail.clear()
        self._peak = 0.0
        self.master.title(f"MilkDrop 预设测试器 — {path.parent.name}/{path.stem}"
                          + ("" if rc == 0 else f"  (load rc={rc})"))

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
            self._load(files[0])
            return
        i = files.index(self.current)
        self._load(files[(i + delta) % len(files)])
        self._sync_lists(self.current)

    def _sync_lists(self, path: pathlib.Path):
        for ci, name in enumerate(self.groups):
            if path in self.groups[name]:
                self.cat_list.selection_clear(0, tk.END)
                self.cat_list.selection_set(ci)
                self._on_cat(None)
                idx = self.groups[name].index(path)
                self.preset_list.selection_clear(0, tk.END)
                self.preset_list.selection_set(idx)
                self.preset_list.see(idx)
                return

    def _prev(self):
        self._step(-1)

    def _next(self):
        self._step(1)

    def _toggle_pause(self):
        self.paused = not self.paused

    # -- 渲染循环 ------------------------------------------------------
    def _tick(self):
        if not self.paused and self.bridge is not None:
            t0 = time.perf_counter()
            ppm = self.bridge.render_ppm()
            self._frame_ms = (time.perf_counter() - t0) * 1000.0
            try:
                img = tk.PhotoImage(data=ppm, format="PPM")
                self.canvas.configure(image=img)
                self.canvas.image = img  # 防 GC
            except tk.TclError:
                pass
            b = self.bridge.brightness()
            self._peak = max(self._peak, b)
            self._tail.append(b)
            if len(self._tail) > DECAY_WINDOW:
                self._tail.pop(0)
            self._update_status()
            self.master.after(30, self._tick)
        else:
            self.master.after(60, self._tick)

    def _update_status(self):
        if self.current is None:
            self.status.config(text="未选择预设")
            return
        tail = statistics.median(self._tail) if self._tail else 0.0
        verdict = "✅ 稳定" if tail >= DECAY_THRESHOLD else "❌ 衰减到黑"
        self.status.config(
            text=f"{self.current.parent.name}/{self.current.stem}   "
                 f"{self._frame_ms:.0f}ms/帧   峰值 {self._peak:.0f}   "
                 f"近期 {tail:.1f}   {verdict}")

    # -- 全量扫描 ------------------------------------------------------
    def _remeasure(self):
        self._tail.clear()
        self._peak = 0.0

    def _scan_category(self):
        name = self._cat_name()
        if name is None:
            return
        files = self.groups.get(name, [])
        if not files:
            return

        def work():
            bridge = ProjectMBridge(200, 120)
            bad = []
            rows = []
            for p in files:
                bridge.destroy()
                bridge = ProjectMBridge(200, 120)
                rc = bridge.load(p)
                vals = []
                t0 = time.time()
                while time.time() - t0 < DECAY_SECONDS:
                    bridge.render_ppm()
                    vals.append(bridge.brightness())
                    time.sleep(0.08)
                tail = statistics.median(vals[-DECAY_WINDOW:]) if vals else 0.0
                peak = max(vals) if vals else 0.0
                tag = "OK" if tail >= DECAY_THRESHOLD else "DECAY"
                if tag == "DECAY":
                    bad.append(p.stem)
                rows.append(f"  {p.stem:<26} rc={rc} 峰 {peak:5.1f} "
                            f"尾 {tail:5.1f}  {tag}")
            bridge.destroy()

            report = [f"分类 {name}：{len(files)} 个预设，"
                      f"衰减 {len(bad)} 个"] + rows
            text = "\n".join(report)
            log_dir = ROOT / "tools" / "logs"
            log_dir.mkdir(parents=True, exist_ok=True)
            log = log_dir / f"milkdrop-audit-{int(time.time())}.txt"
            log.write_text(text, encoding="utf-8")
            self.master.after(0, lambda: messagebox.showinfo(
                "扫描完成",
                f"{len(files)} 个预设，衰减 {len(bad)} 个\n\n{text[:800]}"
                f"\n\n完整报告：{log}"))

        threading.Thread(target=work, daemon=True).start()
        self.status.config(text=f"正在扫描 {name}…（{len(files)} 个预设）")


def main() -> int:
    if os.name != "nt":
        print("SKIP: 仅 Windows（桥使用 WGL 上下文）")
        return 0
    root = tk.Tk()
    PreviewApp(root)
    root.mainloop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
