"""Android 平台构建包。"""

from __future__ import annotations

__all__ = ["AndroidBuilder"]


def __getattr__(name: str):
    if name == "AndroidBuilder":
        from installer.build.android.build import AndroidBuilder
        return AndroidBuilder
    raise AttributeError(name)
