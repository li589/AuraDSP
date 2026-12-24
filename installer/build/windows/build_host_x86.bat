@echo off
setlocal
cd /d "%~dp0..\..\.."

rem TLS-98: check every step's exit code, build tree under
rem test\build\<name>\ per repo rule, probe the VS generator
rem instead of hardcoding one version, and judge success by a
rem freshly built exe (stale exe deleted before building).
set BUILD_DIR=test\build\host-x86
set EXE=core\desktop\windows\out\Release\plugin_host_x86.exe

echo === AuraDSP: Build 32-bit Bit-Bridge Host (plugin_host_x86.exe) ===
if not exist %BUILD_DIR%\CMakeCache.txt (
    echo Configuring 32-bit build tree in %BUILD_DIR%...
    cmake -S core\desktop\windows -B %BUILD_DIR% -G "Visual Studio 18 2026" -A Win32
    if errorlevel 1 (
        echo VS18 generator unavailable, trying VS17...
        cmake -S core\desktop\windows -B %BUILD_DIR% -G "Visual Studio 17 2022" -A Win32
    )
    if errorlevel 1 (
        echo [ERROR] cmake configure failed.
        exit /b 1
    )
)

if exist %EXE% del /q %EXE%

echo Building plugin_host_x86 in Release mode...
cmake --build %BUILD_DIR% --config Release --target plugin_host_x86
if errorlevel 1 (
    echo [ERROR] cmake build failed.
    exit /b 1
)

if exist %EXE% (
    echo [SUCCESS] plugin_host_x86.exe built successfully.
) else (
    echo [ERROR] plugin_host_x86.exe missing after successful build.
    exit /b 1
)
