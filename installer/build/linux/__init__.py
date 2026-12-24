"""Linux 平台构建包。"""

from __future__ import annotations

__all__ = ["LinuxBuilder"]


def __getattr__(name: str):
    if name == "LinuxBuilder":
        from installer.build.linux.build import LinuxBuilder
        return LinuxBuilder
    raise AttributeError(name)
