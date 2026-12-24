"""AuraDSP 统一构建系统。

定位：所有平台的构建功能集中在此目录，与打包系统（packkit）解耦。

目录结构：
  installer/build/
    __init__.py     - 包定义
    build.py        - 统一构建入口（BuildSystem + CLI）
    params.py       - 参数解析/旧参兼容/校验
    common.py       - 共享函数（日志、工具链、进程）
    windows/        - Windows 平台构建（委托 build_windows.ps1）
    linux/          - Linux 平台构建（CMake/projectM/Flutter/sync）
    android/        - Android 平台构建（Flutter APK/AAB/KSU）
    tests/          - 构建层测试

设计原则：
  1. 构建与打包解耦：构建只产出二进制，打包负责封装
  2. 平台独立：每个平台有独立的构建器
  3. 统一接口：通过统一的 CLI 和 API 调用
  4. 向后兼容：保留 pack.py --build 与旧 PowerShell 参数
"""

__version__ = "1.0.0"
__all__ = ["BuildSystem", "BuildParams", "Platform", "BuildConfig",
           "WindowsBuilder", "LinuxBuilder", "AndroidBuilder"]


def __getattr__(name: str):
    if name == "BuildSystem":
        from installer.build.build import BuildSystem
        return BuildSystem
    if name in ("BuildParams", "Platform", "BuildConfig"):
        from installer.build import params as _params
        return getattr(_params, name)
    if name == "WindowsBuilder":
        from installer.build.windows.build import WindowsBuilder
        return WindowsBuilder
    if name == "LinuxBuilder":
        from installer.build.linux.build import LinuxBuilder
        return LinuxBuilder
    if name == "AndroidBuilder":
        from installer.build.android.build import AndroidBuilder
        return AndroidBuilder
    raise AttributeError(name)
