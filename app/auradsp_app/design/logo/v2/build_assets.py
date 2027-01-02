# -*- coding: utf-8 -*-
"""AuraDSP v2 品牌资产生成：Impulse Core（脉冲核心）。

owner 2027-01-02 选定 D 方向（candidates-2027-01 概念集第四象限截图为原型）。
几何：四弧断环（响应层）+ 中心 ECG 冲激（瞬态轴）；256 网格。
色彩：docx §07 统一视觉系统建议 —— 石墨黑 #101319 / 冰青 #72DCE5 /
冷白 #D9F2F4 / 蓝灰 #8B9AA6。字标双色（Aura 冷白 / DSP 冰青），
字形沿用 typography/build_wordmark.py（Bricolage Grotesque 700 转曲）。

用法：python app/auradsp_app/design/logo/v2/build_assets.py
依赖：Pillow / numpy / fontTools + Edge（无头渲染）。
"""
import io
import os
import struct
import subprocess
import sys
import tempfile
import time

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))))
sys.path.insert(0, os.path.join(ROOT, "app", "auradsp_app", "design", "logo", "typography"))
import build_wordmark as W  # noqa: E402

OUT = HERE
ICONS = os.path.join(OUT, "icons")
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"

# ---- 色彩（docx §07 建议色） ------------------------------------------------
TILE = "#101319"          # 石墨黑：深色底 / 应用图标
ICE = "#72DCE5"           # 冰青：主识别色
COOL = "#D9F2F4"          # 冷白：反白图形 / 文字
BLUEGRAY = "#8B9AA6"      # 蓝灰：辅助 / 次级

RING_DARK = [("0", "#EAF6F8"), ("0.55", "#C3D3DE"), ("1", "#8B9AA6")]
IMP_DARK = [("0", "#9BF2EC"), ("0.5", "#72DCE5"), ("1", "#2EC4DE")]
RING_LIGHT = [("0", "#5E7386"), ("1", "#31435A")]
IMP_LIGHT = [("0", "#0891B2"), ("1", "#0E7490")]
WORD_A_DARK, WORD_B_DARK = "#F2F6F9", "#72DCE5"
WORD_A_LIGHT, WORD_B_LIGHT = "#16202B", "#0891B2"
TAG_DARK, TAG_LIGHT = "#8B9AA6", "#5E7386"

# ---- 几何（256 网格） -------------------------------------------------------
# 断环：R=96，四弧各 62°，四维方向（上/下/左/右）留 28° 缺口供冲激轴穿过。
RING_R = 96.0
ARC_PATHS = [
    "M221.15 104.78A96 96 0 0 0 151.22 34.85",   # 右上
    "M104.78 34.85A96 96 0 0 0 34.85 104.78",    # 左上
    "M34.85 151.22A96 96 0 0 0 104.78 221.15",   # 左下
    "M151.22 221.15A96 96 0 0 0 221.15 151.22",  # 右下
]
# 冲激：基线 y=128；左右尾线穿过水平缺口；双小 blip + 主峰(128,26) + 谷(141,198)。
IMP_FULL = ("M18 128L88 128L98 108L108 128L128 26L141 198L152 108L162 128L238 128")
# 小尺寸简化：去尾线与 blip，加粗笔画，16px 仍可读。
IMP_SMALL = "M98 128L128 22L146 202L160 128"


def grad(stops, gid, x1, y1, x2, y2):
    s = "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops)
    return (f'<linearGradient id="{gid}" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" '
            f'gradientUnits="userSpaceOnUse">{s}</linearGradient>')


def defs_for(kind):
    if kind == "mono":
        return "", "currentColor", "currentColor"
    if kind == "light":
        rs, ims = RING_LIGHT, IMP_LIGHT
    else:
        rs, ims = RING_DARK, IMP_DARK
    d = (grad(rs, "ringGrad", 128, 25, 128, 231)
         + grad(ims, "impGrad", 128, 26, 128, 198))
    return f"<defs>{d}</defs>", "url(#ringGrad)", "url(#impGrad)"


def mark_inner(ring_stroke, imp_stroke, simplified=False):
    imp = IMP_SMALL if simplified else IMP_FULL
    arcs = "".join(
        f'<path d="{p}" fill="none" stroke="RING" stroke-width="{ring_stroke}" '
        f'stroke-linecap="round"/>' for p in ARC_PATHS)
    return (arcs.replace("RING", "{ring}")
            + f'<path d="{imp}" fill="none" stroke="{{imp}}" '
              f'stroke-width="{imp_stroke}" stroke-linecap="round" stroke-linejoin="round"/>')


def body(kind, ring_stroke=13, imp_stroke=10, simplified=False):
    _, ring, imp = defs_for(kind)
    return mark_inner(ring_stroke, imp_stroke, simplified).format(ring=ring, imp=imp)


def svg_mark(kind="dark"):
    defs, _, _ = defs_for(kind)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" '
            f'width="256" height="256" role="img" aria-label="AuraDSP">\n'
            f'  {defs}\n  {body(kind)}\n</svg>\n')


def svg_app_icon():
    defs, _, _ = defs_for("dark")
    scale, off = 0.9, 128.0 * (1.0 - 0.9)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" '
            f'width="256" height="256" role="img" aria-label="AuraDSP">\n'
            f'  {defs}\n'
            f'  <rect width="256" height="256" rx="56" fill="{TILE}"/>\n'
            f'  <rect x="0.5" y="0.5" width="255" height="255" rx="55.5" '
            f'fill="none" stroke="#FFFFFF" stroke-opacity="0.06"/>\n'
            f'  <g transform="translate({off:.2f},{off:.2f}) scale({scale})">'
            f'{body("dark")}</g>\n</svg>\n')


def svg_app_icon_small():
    """16/20/24px 专用：简化冲激 + 加粗断环。"""
    defs, _, _ = defs_for("dark")
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" '
            f'width="256" height="256" role="img" aria-label="AuraDSP">\n'
            f'  {defs}\n'
            f'  <rect width="256" height="256" rx="56" fill="{TILE}"/>\n'
            f'  <rect x="0.5" y="0.5" width="255" height="255" rx="55.5" '
            f'fill="none" stroke="#FFFFFF" stroke-opacity="0.06"/>\n'
            f'  {body("dark", ring_stroke=19, imp_stroke=15, simplified=True)}\n</svg>\n')


def svg_tray(kind="gradient"):
    """托盘：简化冲激放大到画布 ~92%。gradient=深色任务栏彩色；
    light=深任务栏浅字；dark=浅任务栏深字。"""
    if kind == "gradient":
        # 托盘小尺寸：环提亮加粗，16px 仍可读
        defs = ("<defs>" + grad([("0", "#EAF6F8"), ("1", "#AFC2CF")],
                                "ringGrad", 128, 25, 128, 231)
                + grad(IMP_DARK, "impGrad", 128, 26, 128, 198) + "</defs>")
        b = mark_inner(16, 12, True).format(ring="url(#ringGrad)", imp="url(#impGrad)")
    elif kind == "light":
        defs = ""
        b = mark_inner(15, 12, True).format(ring="#E8F1F4", imp=ICE)
    else:
        defs = ""
        b = mark_inner(15, 12, True).format(ring="#31435A", imp="#0E7490")
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" '
            f'width="256" height="256" role="img" aria-label="AuraDSP">\n'
            f'  {defs}\n'
            f'  <g transform="translate(128,128) scale(1.22) translate(-128,-128)">'
            f'{b}</g>\n</svg>\n')


def svg_lockup_h(kind="dark"):
    """横排锁定：标记 72 + 双色字标 cap40（页眉 / README 横幅用）。"""
    defs, _, _ = defs_for(kind)
    fa = WORD_A_DARK if kind == "dark" else WORD_A_LIGHT
    fb = WORD_B_DARK if kind == "dark" else WORD_B_LIGHT
    r = W.build_text_two_tone(cap_px=40.0, fill_a=fa, fill_b=fb)
    x0, y0, x1, y1 = r["ink"]
    mark_size, gap = 72.0, 22.0
    scale = mark_size / 256.0
    wx = mark_size + gap - x0
    width = wx + (x1 - x0) + 8.0
    height = 72.0
    ty = (height - (y1 - y0)) / 2 - y0
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:.2f} {height:.2f} '
            f'width="{width:.2f}" height="{height:.2f}" role="img" aria-label="AuraDSP">\n'
            f'  {defs}\n'
            f'  <g transform="scale({scale:.6f})">{body(kind)}</g>\n'
            f'  <g transform="translate({wx:.2f},{ty:.2f})">'
            f'<path d="{r["d_a"]}" fill="{fa}"/><path d="{r["d_b"]}" fill="{fb}"/></g>\n'
            f'</svg>\n'), width, height


def svg_lockup_stacked(kind="dark"):
    """竖排锁定（原型形态）：标记 + 双色字标 + IMPULSE CORE 标语。"""
    defs, _, _ = defs_for(kind)
    fa = WORD_A_DARK if kind == "dark" else WORD_A_LIGHT
    fb = WORD_B_DARK if kind == "dark" else WORD_B_LIGHT
    tag = TAG_DARK if kind == "dark" else TAG_LIGHT
    CW = 560.0
    ms = 232.0
    r = W.build_text_two_tone(cap_px=64.0, fill_a=fa, fill_b=fb)
    x0, y0, x1, y1 = r["ink"]
    w = x1 - x0
    wx = (CW - w) / 2 - x0
    wy = 300.0 - y0
    t = W.build_text("IMPULSE CORE", weight=600, cap_px=17.0, tracking=150.0)
    tx0, ty0, tx1, ty1 = t["ink"]
    tw = tx1 - tx0
    ttx = (CW - tw) / 2 - tx0
    tty = 402.0 - ty0
    dash_y = 402.0 + (ty1 - ty0) / 2
    dl0 = (CW - tw) / 2 - 64
    dl1 = (CW - tw) / 2 - 28
    dr0 = (CW + tw) / 2 + 28
    dr1 = (CW + tw) / 2 + 64
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {CW:.0f} 470" '
            f'width="{CW:.0f}" height="470" role="img" aria-label="AuraDSP — Impulse Core">\n'
            f'  {defs}\n'
            f'  <g transform="translate({(CW - ms) / 2:.2f},16) scale({ms / 256:.6f})">'
            f'{body(kind)}</g>\n'
            f'  <g transform="translate({wx:.2f},{wy:.2f})">'
            f'<path d="{r["d_a"]}" fill="{fa}"/><path d="{r["d_b"]}" fill="{fb}"/></g>\n'
            f'  <g transform="translate({ttx:.2f},{tty:.2f})">'
            f'<path d="{t["d"]}" fill="{tag}"/></g>\n'
            f'  <path d="M{dl0:.1f} {dash_y:.1f}H{dl1:.1f}M{dr0:.1f} {dash_y:.1f}H{dr1:.1f}" '
            f'stroke="{tag}" stroke-width="2.5" stroke-linecap="round"/>\n'
            f'</svg>\n')


def write(path, text):
    io.open(path, "w", encoding="utf-8", newline="").write(text)


# ---------------------------------------------------------------- rendering
def render_svg(svg_path, out_png, width, height, dsf=1):
    html_path = os.path.join(OUT, "_render_tmp.html")
    slug = os.path.basename(svg_path)
    write(html_path, (
        "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>"
        "html,body{margin:0;padding:0;background:transparent;overflow:hidden}"
        "img{display:block;width:100vw;height:100vh;object-fit:contain}"
        "</style></head><body><img src=\"" + slug + "\"></body></html>"))
    for attempt in range(4):
        args = [
            EDGE, "--headless=new", "--disable-gpu", "--no-sandbox",
            "--no-first-run", "--no-default-browser-check",
            f"--user-data-dir={os.path.join(tempfile.gettempdir(), 'aura_edge_v2_' + str(os.getpid()))}",
            "--hide-scrollbars", f"--force-device-scale-factor={dsf}",
            "--default-background-color=00000000",
            f"--window-size={width},{height}", "--virtual-time-budget=4000",
            f"--screenshot={out_png}", "file:///" + html_path.replace("\\", "/"),
        ]
        if os.path.exists(out_png):
            os.remove(out_png)
        p = subprocess.run(args, timeout=90, capture_output=True,
                           creationflags=0x08000000)
        for _ in range(60):
            if os.path.exists(out_png) and os.path.getsize(out_png) > 0:
                return out_png
            time.sleep(0.25)
        print("edge retry", attempt, p.returncode,
              p.stderr.decode("utf-8", "replace")[-400:])
    raise RuntimeError("render failed: " + svg_path)


def resize_rgba(im, w, h):
    arr = np.asarray(im.convert("RGBA"), dtype=np.float32)
    a = arr[..., 3:4] / 255.0
    pm = np.concatenate([arr[..., :3] * a, arr[..., 3:4]], axis=2).astype(np.uint8)
    out = Image.fromarray(pm, "RGBA").resize((w, h), Image.LANCZOS)
    o = np.asarray(out, dtype=np.float32)
    ao = o[..., 3:4] / 255.0
    rgb = np.where(ao > 1e-6, o[..., :3] / np.maximum(ao, 1e-6), 0.0)
    rgb = np.clip(rgb, 0, 255)
    return Image.fromarray(
        np.concatenate([rgb, o[..., 3:4]], axis=2).astype(np.uint8), "RGBA")


def trim(im, pad=12):
    bbox = im.getchannel("A").getbbox()
    if not bbox:
        return im
    im = im.crop(bbox)
    canvas = Image.new("RGBA", (im.width + pad * 2, im.height + pad * 2), (0, 0, 0, 0))
    canvas.paste(im, (pad, pad))
    return canvas


def write_png(im, path, size=None):
    if size:
        im = resize_rgba(im, size, size)
    im.save(path, "PNG", optimize=True)


def write_ico(images, path):
    entries = []
    for size, im in images:
        buf = io.BytesIO()
        im.save(buf, "PNG", optimize=True)
        entries.append((size, buf.getvalue()))
    entries.sort(key=lambda x: x[0])
    head = struct.pack("<HHH", 0, 1, len(entries))
    off = 6 + 16 * len(entries)
    dirs, blobs = b"", []
    for size, data in entries:
        b = 0 if size >= 256 else size
        dirs += struct.pack("<BBBBHHII", b, b, 0, 0, 1, 32, len(data), off)
        off += len(data)
        blobs.append(data)
    io.open(path, "wb").write(head + dirs + b"".join(blobs))


# ---------------------------------------------------------------- preview
def build_preview():
    return f"""<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>AuraDSP · v2 Impulse Core</title>
<style>
  @font-face {{ font-family:'AuraDisplay'; src:url('../../../assets/fonts/BricolageGrotesque.ttf'); font-weight:100 900; }}
  :root {{ --bg:#0b0d11; --tile:#101319; --line:#242c36; --text:#e8eef2; --dim:#8b9aa6; --ice:#72dce5; --cool:#d9f2f4; }}
  * {{ box-sizing:border-box; }}
  body {{ margin:0; padding:44px 40px 64px; background:var(--bg); color:var(--text); font-family:'AuraDisplay','Segoe UI',sans-serif; }}
  h1 {{ font-size:30px; font-weight:700; margin:0 0 6px; letter-spacing:-.01em; }}
  h1 .g {{ color:var(--ice); }}
  .sub {{ color:var(--dim); font-family:Consolas,monospace; font-size:12px; letter-spacing:.04em; margin-bottom:34px; }}
  .card {{ background:#0e1218; border:1px solid var(--line); border-radius:14px; padding:26px; margin-bottom:18px; }}
  .label {{ font-family:Consolas,monospace; font-size:10px; letter-spacing:.08em; color:var(--dim); margin-bottom:18px; }}
  .hero {{ display:flex; align-items:center; justify-content:center; padding:40px 24px; border-radius:12px; background:var(--tile); border:1px solid rgba(255,255,255,.05); }}
  .hero img {{ width:min(430px,86%); }}
  .lighthero {{ background:#f4f6f8; border-color:#dfe5ea; }}
  .grid2 {{ display:grid; grid-template-columns:1fr 1fr; gap:18px; }}
  .row {{ display:flex; align-items:flex-end; gap:22px; flex-wrap:wrap; }}
  .sz {{ display:flex; flex-direction:column; align-items:center; gap:8px; }}
  .sz .tile {{ background:var(--tile); border:1px solid rgba(255,255,255,.06); display:grid; place-items:center; }}
  .sz span {{ font-family:Consolas,monospace; font-size:10px; color:var(--dim); }}
  .t256 {{ width:256px; height:256px; border-radius:56px; }}
  .t128 {{ width:128px; height:128px; border-radius:28px; }}
  .t64 {{ width:64px; height:64px; border-radius:17px; }}
  .t32 {{ width:32px; height:32px; border-radius:9px; }}
  .t16 {{ width:16px; height:16px; border-radius:5px; }}
  .tile img {{ width:100%; height:100%; display:block; }}
  .lightbg {{ background:#f4f6f8 !important; border-color:#dfe5ea !important; }}
  .taskbar {{ display:flex; align-items:center; gap:20px; padding:10px 18px; border-radius:10px; background:#20242a; }}
  .taskbar.light {{ background:#f0f2f4; margin-top:10px; }}
  .taskbar img {{ display:block; }}
  .taskbar .cap {{ font-family:Consolas,monospace; font-size:10px; color:#9aa3b2; margin-right:6px; }}
  .taskbar.light .cap {{ color:#6e7a86; }}
  .colors {{ display:grid; grid-template-columns:repeat(6,1fr); gap:10px; }}
  .sw {{ border-radius:8px; height:74px; border:1px solid rgba(255,255,255,.07); padding:9px 10px; display:flex; flex-direction:column; justify-content:flex-end; font-family:Consolas,monospace; font-size:10px; }}
  .sw b {{ font-weight:600; letter-spacing:.02em; }}
  .specs {{ display:grid; grid-template-columns:repeat(3,1fr); gap:18px; color:var(--dim); font-size:13px; line-height:1.65; }}
  .specs b {{ color:var(--text); display:block; font-size:12px; letter-spacing:.02em; margin-bottom:3px; font-family:Consolas,monospace; }}
  .mono-dark {{ color:#e8f1f4; }} .mono-light {{ color:#16202b; background:#f4f6f8; border-radius:10px; padding:10px; }}
  .foot {{ color:var(--dim); font-size:12px; line-height:1.7; }}
  code {{ font-family:Consolas,monospace; color:var(--ice); }}
  @media (max-width:900px) {{ .grid2 {{ grid-template-columns:1fr; }} .colors {{ grid-template-columns:repeat(3,1fr); }} .specs {{ grid-template-columns:1fr; }} }}
</style></head><body>
  <h1>AuraDSP <span class="g">Impulse Core</span></h1>
  <div class="sub">V2 · DIRECTION D · ICE CYAN / COOL WHITE · 2027-01-02 · OWNER 选定原型：概念集第四象限</div>

  <div class="card">
    <div class="label">01 / PRIMARY LOCKUP · DARK（原型形态：竖排 + 标语）</div>
    <div class="hero"><img src="auradsp-lockup-stacked-dark.svg" alt="AuraDSP"></div>
  </div>

  <div class="card">
    <div class="label">02 / LIGHT THEME LOCKUP</div>
    <div class="hero lighthero"><img src="auradsp-lockup-stacked-light.svg" alt="AuraDSP"></div>
  </div>

  <div class="card">
    <div class="label">03 / HORIZONTAL LOCKUP（页眉 / 横幅）</div>
    <div class="hero" style="padding:26px"><img src="auradsp-lockup-dark.svg" style="width:min(560px,90%)" alt=""></div>
    <div class="hero lighthero" style="padding:26px;margin-top:10px"><img src="auradsp-lockup-light.svg" style="width:min(560px,90%)" alt=""></div>
  </div>

  <div class="grid2">
    <div class="card">
      <div class="label">04 / APP ICON</div>
      <div class="row">
        <div class="sz"><div class="tile t256"><img src="icons/auradsp-app-256.png" alt=""></div><span>256</span></div>
        <div class="sz"><div class="tile t64"><img src="icons/auradsp-app-64.png" alt=""></div><span>64</span></div>
        <div class="sz"><div class="tile t32"><img src="icons/auradsp-app-32.png" alt=""></div><span>32</span></div>
        <div class="sz"><div class="tile t16"><img src="icons/auradsp-app-16.png" alt=""></div><span>16</span></div>
      </div>
    </div>
    <div class="card">
      <div class="label">05 / LIGHT BACKGROUND</div>
      <div class="row">
        <div class="sz"><div class="tile t128 lightbg"><img src="icons/auradsp-app-128.png" alt=""></div><span>128</span></div>
        <div class="sz"><div class="tile t64 lightbg"><img src="icons/auradsp-app-64.png" alt=""></div><span>64</span></div>
        <div class="sz"><div class="tile t32 lightbg"><img src="icons/auradsp-app-32.png" alt=""></div><span>32</span></div>
        <div class="sz"><div class="tile t16 lightbg"><img src="icons/auradsp-app-16.png" alt=""></div><span>16</span></div>
      </div>
    </div>
  </div>

  <div class="card">
    <div class="label">06 / TRAY · 16–40 PX</div>
    <div class="taskbar">
      <span class="cap">DARK</span>
      <img src="icons/auradsp-tray-40.png" width="40" alt=""><img src="icons/auradsp-tray-32.png" width="32" alt="">
      <img src="icons/auradsp-tray-24.png" width="24" alt=""><img src="icons/auradsp-tray-20.png" width="20" alt="">
      <img src="icons/auradsp-tray-16.png" width="16" alt="">
    </div>
    <div class="taskbar light">
      <span class="cap">LIGHT</span>
      <img src="icons/auradsp-tray-dark-40.png" width="40" alt=""><img src="icons/auradsp-tray-dark-32.png" width="32" alt="">
      <img src="icons/auradsp-tray-dark-24.png" width="24" alt=""><img src="icons/auradsp-tray-dark-20.png" width="20" alt="">
      <img src="icons/auradsp-tray-dark-16.png" width="16" alt="">
    </div>
  </div>

  <div class="card">
    <div class="label">07 / SYMBOL · MONO · WORDMARK</div>
    <div class="row" style="align-items:center">
      <img src="auradsp-mark.svg" width="120" alt="">
      <span class="mono-dark"><img src="auradsp-mark-mono.svg" width="96" alt=""></span>
      <span class="mono-light"><img src="auradsp-mark-mono.svg" width="96" alt=""></span>
      <img src="auradsp-wordmark-two-dark.svg" width="340" alt="">
    </div>
  </div>

  <div class="card">
    <div class="label">08 / COLOR（docx §07 统一视觉系统建议色）</div>
    <div class="colors">
      <div class="sw" style="background:#101319;color:#D9F2F4"><b>#101319</b><span>石墨黑 · 深色底</span></div>
      <div class="sw" style="background:#72DCE5;color:#062A30"><b>#72DCE5</b><span>冰青 · 主识别</span></div>
      <div class="sw" style="background:#D9F2F4;color:#101319"><b>#D9F2F4</b><span>冷白 · 反白</span></div>
      <div class="sw" style="background:#8B9AA6;color:#101319"><b>#8B9AA6</b><span>蓝灰 · 辅助</span></div>
      <div class="sw" style="background:#0E7490;color:#fff"><b>#0E7490</b><span>浅底冲激</span></div>
      <div class="sw" style="background:#16202B;color:#D9F2F4"><b>#16202B</b><span>浅底字标</span></div>
    </div>
  </div>

  <div class="card">
    <div class="label">09 / SPECS</div>
    <div class="specs">
      <div><b>CONSTRUCTION</b>256 网格；断环 R=96、笔画 13、四弧各 62°，上/下/左/右留 28° 缺口；冲激基线 y=128，主峰 (128,26)、谷 (141,198)，双 blip 峰 y=108，尾线 x=18/238，笔画 10，圆头圆角。</div>
      <div><b>CLEAR SPACE</b>竖排锁定最小留白 = 字标大写高度的 50%；图标四周至少保留圆角半径的 1/2。标语 IMPULSE CORE 字距 +150 font units，两侧短划与标语同色。</div>
      <div><b>MINIMUM SIZE</b>符号单独 ≥16px；横排锁定 ≥96px 宽。16/20/24px App 与托盘用简化版（去尾线/blip、环笔画 19、冲激笔画 15）。</div>
    </div>
  </div>

  <p class="foot">字标已转曲（Bricolage Grotesque 700，双色 Aura/DSP），不依赖字体。<br>
  全套导出：<code>icons/auradsp-app-*.png</code>（16–1024）、<code>icons/auradsp.ico</code>、<code>icons/auradsp-tray.ico</code>、竖排/横排锁定 PNG。<br>
  重建：<code>python app/auradsp_app/design/logo/v2/build_assets.py</code>。定稿以 owner 目检为准；目检通过后统一替换各端与官网图标。</p>
</body></html>"""


def main():
    os.makedirs(ICONS, exist_ok=True)
    for kind in ("dark", "light", "mono"):
        name = "auradsp-mark.svg" if kind == "dark" else f"auradsp-mark-{kind}.svg"
        write(os.path.join(OUT, name), svg_mark(kind))
    for kind in ("dark", "light"):
        svg, w, h = svg_lockup_h(kind)
        write(os.path.join(OUT, f"auradsp-lockup-{kind}.svg"), svg)
        write(os.path.join(OUT, f"auradsp-lockup-stacked-{kind}.svg"),
              svg_lockup_stacked(kind))
    write(os.path.join(OUT, "auradsp-app-icon.svg"), svg_app_icon())
    write(os.path.join(OUT, "auradsp-app-icon-small.svg"), svg_app_icon_small())
    for kind in ("gradient", "light", "dark"):
        name = "auradsp-tray.svg" if kind == "gradient" else f"auradsp-tray-{kind}.svg"
        write(os.path.join(OUT, name), svg_tray(kind))
    for kind, fa, fb in (("dark", WORD_A_DARK, WORD_B_DARK),
                         ("light", WORD_A_LIGHT, WORD_B_LIGHT)):
        svg, _ = W.wordmark_two_svg(fill_a=fa, fill_b=fb)
        write(os.path.join(OUT, f"auradsp-wordmark-two-{kind}.svg"), svg)

    tmp = os.path.join(tempfile.gettempdir(), "auradsp_logo_v2_masters")
    os.makedirs(tmp, exist_ok=True)
    app_master = render_svg(os.path.join(OUT, "auradsp-app-icon.svg"),
                            os.path.join(tmp, "app.png"), 1024, 1024)
    app_small_master = render_svg(os.path.join(OUT, "auradsp-app-icon-small.svg"),
                                  os.path.join(tmp, "app-small.png"), 1024, 1024)
    tray_master = render_svg(os.path.join(OUT, "auradsp-tray.svg"),
                             os.path.join(tmp, "tray.png"), 1024, 1024)
    tray_dark_master = render_svg(os.path.join(OUT, "auradsp-tray-dark.svg"),
                                  os.path.join(tmp, "tray-dark.png"), 1024, 1024)
    mark_master = render_svg(os.path.join(OUT, "auradsp-mark.svg"),
                             os.path.join(tmp, "mark.png"), 1024, 1024)
    stack_dark = render_svg(os.path.join(OUT, "auradsp-lockup-stacked-dark.svg"),
                            os.path.join(tmp, "stack-dark.png"), 1120, 940)
    stack_light = render_svg(os.path.join(OUT, "auradsp-lockup-stacked-light.svg"),
                             os.path.join(tmp, "stack-light.png"), 1120, 940)
    lock_dark = render_svg(os.path.join(OUT, "auradsp-lockup-dark.svg"),
                           os.path.join(tmp, "lock-dark.png"), 2000, 480)
    lock_light = render_svg(os.path.join(OUT, "auradsp-lockup-light.svg"),
                            os.path.join(tmp, "lock-light.png"), 2000, 480)

    app = Image.open(app_master).convert("RGBA")
    app_small = Image.open(app_small_master).convert("RGBA")
    tray = Image.open(tray_master).convert("RGBA")
    tray_dark = Image.open(tray_dark_master).convert("RGBA")
    mark = Image.open(mark_master).convert("RGBA")

    app_sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256, 512, 1024]
    tray_sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    for s in app_sizes:
        src = app_small if s <= 24 else app
        write_png(src, os.path.join(ICONS, f"auradsp-app-{s}.png"), s)
    for s in tray_sizes:
        write_png(tray, os.path.join(ICONS, f"auradsp-tray-{s}.png"), s)
    for s in (16, 20, 24, 32, 40):
        write_png(tray_dark, os.path.join(ICONS, f"auradsp-tray-dark-{s}.png"), s)
    write_png(mark, os.path.join(ICONS, "auradsp-mark-512.png"), 512)
    write_png(mark, os.path.join(ICONS, "auradsp-mark-1024.png"), 1024)

    write_ico(
        [(16, resize_rgba(app_small, 16, 16)),
         (20, resize_rgba(app_small, 20, 20)),
         (24, resize_rgba(app_small, 24, 24)),
         (32, resize_rgba(app, 32, 32)),
         (40, resize_rgba(app, 40, 40)),
         (48, resize_rgba(app, 48, 48)),
         (64, resize_rgba(app, 64, 64)),
         (128, resize_rgba(app, 128, 128)),
         (256, resize_rgba(app, 256, 256))],
        os.path.join(ICONS, "auradsp.ico"))
    write_ico([(s, resize_rgba(tray, s, s)) for s in (16, 20, 24, 32, 40, 48, 64)],
              os.path.join(ICONS, "auradsp-tray.ico"))

    for name, src in (("dark", lock_dark), ("light", lock_light),
                      ("stacked-dark", stack_dark), ("stacked-light", stack_light)):
        im = trim(Image.open(src).convert("RGBA"), 24)
        im.save(os.path.join(ICONS, f"auradsp-lockup-{name}.png"), "PNG", optimize=True)

    write(os.path.join(OUT, "preview.html"), build_preview())
    tmp_html = os.path.join(OUT, "_render_tmp.html")
    if os.path.exists(tmp_html):
        os.remove(tmp_html)
    print("assets:", OUT)
    print("icons:", ICONS)


if __name__ == "__main__":
    main()