"""锁屏解锁的纯逻辑层（2026-12-06）。

设备重启后会停在锁屏（`dumpsys user` 显示 `RUNNING_LOCKED`，`dumpsys
window` 有 `isKeyguardShowing=true`）。此时 adb 仍然可用（调试密钥已
授权），但 `am start` 会报 `Activity class does not exist` —— 不是包坏
了，是设备没解锁。本模块把「判状态 / 算图案点 / 生成注入序列 / 打码」
收成纯函数，由 `deploy.py --unlock` 驱动，因此主机侧不接设备也能覆盖
全部分支。

血纪律（用户 2026-12-06 裁定）：**本模块任何返回值都不得包含凭据内容**；
`mask_secret()` 是唯一允许写进日志的凭据描述。
"""

from __future__ import annotations

import re

#: 支持的解锁模式。`password` 与 `pin` 走同一套 `input text` 注入，
#: 差别只在是否校验「纯数字」。
UNLOCK_MODES = ("pin", "password", "pattern")

#: 唤醒键（KEYCODE_WAKEUP = 224）与确认键（KEYCODE_ENTER = 66）。
WAKEUP_KEYEVENT = 224
ENTER_KEYEVENT = 66

Rect = tuple[int, int, int, int]

# `input text` 直出安全集：不含空白/引号/重定向字符，无需加壳。
_SAFE_TEXT_RE = re.compile(r"[A-Za-z0-9_.@%+:=/-]+")
# 3×3 图案的单个节点编号（1=左上，9=右下）。
_POINT_RE = re.compile(r"[1-9]")
# 序列整体校验：节点之间只允许「一个分隔符」——`-` / `,` / 空白各算一种，
# 所以 `1--2`、`1-10` 这类手抖写法一律拒绝，而不是猜着解析。
_STRICT_SEQ_RE = re.compile(r"[1-9](?:(?:-|,|\s+)[1-9])*")


# ---------------------------------------------------------------------------
# 状态判定
# ---------------------------------------------------------------------------

def _dump_bool(dump: str, name: str) -> bool | None:
    """取 `name=true|false`。同名键出现多次时「任一 true 即 true」。

    `dumpsys window` 会把 isKeyguardShowing 打多份（分屏/多 Display），
    只要有一处为 true 就算锁屏 —— 宁可多试一次注入，也不要在锁屏态
    直接报「已解锁」。
    """
    saw_false = False
    for m in re.finditer(rf"{re.escape(name)}=(true|false)", dump or ""):
        if m.group(1) == "true":
            return True
        saw_false = True
    return False if saw_false else None


def parse_lock_state(window_dump: str, user_dump: str) -> str:
    """返回 `"unlocked"` / `"locked"` / `"unknown"`。

    优先级（2026-12-06 D2 实测修正）：

    1. `dumpsys window` 的 `isKeyguardShowing=true` → 直接判锁定。
       **Keyguard 优先于用户态**：FBE 设备息屏只重锁 Keyguard，用户态
       可能仍是 `RUNNING_UNLOCKED`（2026-12-06 实测：锁屏界面 +
       `RUNNING_UNLOCKED` 并存，此时 `am start` 依然被 Keyguard 挡住）。
    2. 其次 `dumpsys user` 的 `RUNNING_LOCKED/UNLOCKED`；
    3. 再次 `mDreamingLockscreen=` / `mScreenLocked=`；
    4. 都没有 → `"unknown"`（调用方仍会尝试注入，再按轮询结果判定）。
    """
    keyguard = _dump_bool(window_dump, "isKeyguardShowing")
    if keyguard:
        return "locked"

    user_text = user_dump or ""
    m = re.search(r"0=(RUNNING_UNLOCKED|RUNNING_LOCKED)", user_text)
    if m is None:
        m = re.search(r"(RUNNING_UNLOCKED|RUNNING_LOCKED)", user_text)
    if m is not None:
        if m.group(1) == "RUNNING_LOCKED":
            return "locked"
        # R13（2026-12-06 审查）：RUNNING_UNLOCKED 不能单独作为放行依据。
        # FBE 设备息屏只重锁 Keyguard，用户态可能不翻转；窗口侧若同时报
        # mDreamingLockscreen / mScreenLocked，两者冲突时返回 unknown，让
        # 调用方继续注入并按轮询复验，而不是跳过注入后误报成功。
        if (_dump_bool(window_dump, "mDreamingLockscreen")
                or _dump_bool(window_dump, "mScreenLocked")):
            return "unknown"
        return "unlocked"

    if _dump_bool(window_dump, "mDreamingLockscreen"):
        return "locked"
    if keyguard is False and not _dump_bool(window_dump, "mScreenLocked"):
        return "unlocked"
    return "unknown"


# ---------------------------------------------------------------------------
# 几何
# ---------------------------------------------------------------------------

def _check_rect(rect: Rect) -> Rect:
    try:
        x, y, w, h = (int(v) for v in rect)
    except (TypeError, ValueError):
        raise ValueError(f"rect 必须是 (x, y, w, h) 四个整数: {rect!r}")
    if w <= 0 or h <= 0:
        raise ValueError(f"rect 的宽高必须为正: {rect!r}")
    return (x, y, w, h)


def _pattern_indices(seq: str) -> list[int]:
    """`"1-2-3-6-9"` → `[1, 2, 3, 6, 9]`；非法输入抛 ValueError。"""
    if not isinstance(seq, str):
        raise ValueError("图案序列必须是字符串，如 \"1-2-3-6-9\"")
    text = seq.strip()
    if not text:
        raise ValueError("图案序列为空")
    if _STRICT_SEQ_RE.fullmatch(text) is None:
        # R11（2026-12-06 审查）：不回显原值。图案节点序列本身就是凭据，
        # 非法输入同样会整段进终端、CI 与部署日志——只报格式非法与期望写法。
        raise ValueError("图案序列写法非法"
                         "（应为 1..9 之间用 - / , / 空格分隔，如 1-2-3-6-9）")
    return [int(one) for one in _POINT_RE.findall(text)]


def pattern_points(rect: Rect, seq: str) -> list[tuple[int, int]]:
    """把图案序列换算成屏幕坐标（3×3 均分 rect，取每个格子中心）。"""
    x, y, w, h = _check_rect(rect)
    points: list[tuple[int, int]] = []
    for node in _pattern_indices(seq):
        idx = node - 1
        col, row = idx % 3, idx // 3
        cx = x + int(round((col + 0.5) * w / 3))
        cy = y + int(round((row + 0.5) * h / 3))
        points.append((cx, cy))
    return points


def parse_rect(text: str) -> Rect:
    """`"120,1000,1000,1000"` → (120, 1000, 1000, 1000)。"""
    parts = [p.strip() for p in (text or "").split(",")]
    if len(parts) != 4 or not all(parts):
        raise ValueError(f"rect 需 4 个逗号分隔整数（x,y,w,h）: {text!r}")
    try:
        x, y, w, h = (int(p) for p in parts)
    except ValueError:
        raise ValueError(f"rect 含非整数项: {text!r}")
    return _check_rect((x, y, w, h))


def default_pattern_rect(size: tuple[int, int]) -> Rect:
    """图案面板缺省占位：屏幕居中、边长 0.8W 的正方形，中心 y=0.56H。

    D2（1272×2800）→ (127, 1059, 1018, 1018)。仅作兜底；OEM 改了图案面板
    位置时用 `AURADSP_UNLOCK_PATTERN_RECT="x,y,w,h"` 覆盖。
    """
    try:
        w, h = (int(v) for v in size)
    except (TypeError, ValueError):
        raise ValueError(f"size 必须是 (W, H): {size!r}")
    if w <= 0 or h <= 0:
        raise ValueError(f"屏幕尺寸必须为正: {size!r}")
    side = int(round(w * 0.8))
    x = max(0, (w - side) // 2)
    y = max(0, int(round(h * 0.56)) - side // 2)
    return (x, y, side, side)


# ---------------------------------------------------------------------------
# 注入计划
# ---------------------------------------------------------------------------

def _shell_text(secret: str) -> str:
    """`input text` 的实参：安全字符直出，否则加单引号（供设备 sh 解析）。"""
    if _SAFE_TEXT_RE.fullmatch(secret):
        return secret
    return "'" + secret.replace("'", "'\\''") + "'"


def build_unlock_plan(mode: str, secret: str, size: tuple[int, int],
                      pattern_rect: Rect | None = None) -> list[list[str]]:
    """生成依次要执行的 `adb shell input …` 参数列表（每条一个 argv）。

    顺序固定：唤醒(224) → 上滑(0.82H→0.45H) → 输入 → 确认(66)。
    凭据只出现在「输入」那一条里，调用方不得把整个 plan 打进日志。
    """
    try:
        w, h = (int(v) for v in size)
    except (TypeError, ValueError):
        raise ValueError(f"size 必须是 (W, H): {size!r}")
    if w <= 0 or h <= 0:
        raise ValueError(f"屏幕尺寸必须为正: {size!r}")

    cx = w // 2
    plan: list[list[str]] = [
        ["input", "keyevent", str(WAKEUP_KEYEVENT)],
        ["input", "swipe", str(cx), str(int(round(h * 0.82))),
         str(cx), str(int(round(h * 0.45))), "200"],
    ]

    if mode in ("pin", "password"):
        if not secret:
            raise ValueError(f"{mode} 模式的凭据为空")
        if mode == "pin" and not secret.isdigit():
            raise ValueError("PIN 模式只接受数字（字母/空格请改用 --unlock-mode "
                             "password）")
        plan.append(["input", "text", _shell_text(secret)])
        plan.append(["input", "keyevent", str(ENTER_KEYEVENT)])
        return plan

    if mode == "pattern":
        rect = pattern_rect if pattern_rect is not None else \
            default_pattern_rect((w, h))
        points = pattern_points(rect, secret)
        if len(points) < 2:
            raise ValueError("图案序列至少需要 2 个节点才能连线")
        for (x1, y1), (x2, y2) in zip(points, points[1:]):
            plan.append(["input", "swipe", str(x1), str(y1),
                         str(x2), str(y2), "120"])
        plan.append(["input", "keyevent", str(ENTER_KEYEVENT)])
        return plan

    raise ValueError(f"未知解锁模式: {mode!r}（可选 {'/'.join(UNLOCK_MODES)}）")


def mask_secret(mode: str, secret: str) -> str:
    """凭据的唯一可打印形态：只给类型与长度，**绝不回显内容**。"""
    if mode == "pattern":
        try:
            return f"pattern({len(_pattern_indices(secret))} 点)"
        except ValueError:
            return "pattern(? 点)"
    if mode == "pin":
        return f"PIN({len(secret or '')})"
    if mode == "password":
        return f"password({len(secret or '')})"
    raise ValueError(f"未知解锁模式: {mode!r}（可选 {'/'.join(UNLOCK_MODES)}）")
