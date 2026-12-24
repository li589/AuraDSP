"""Windows 平台构建包。"""

from __future__ import annotations

__all__ = ["WindowsBuilder"]


def __getattr__(name: str):
    if name == "WindowsBuilder":
        from installer.build.windows.build import WindowsBuilder
        return WindowsBuilder
    raise AttributeError(name)
