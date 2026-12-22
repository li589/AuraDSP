@echo off
REM Incremental rebuild via root preset: engine + plugin host + direct/chain test exes.
REM 路径不写死：仓库根由 %~dp0 推导；VS 工具链用 %ProgramFiles% 通配
REM 定位 vcvarsall（不钉版本/版次，RV22-TLS-03）。
setlocal
for %%i in ("%~dp0..\..\..") do set "REPO=%%~fi"
cd /d "%REPO%"
set "VCVARS="
for /d %%v in ("%ProgramFiles%\Microsoft Visual Studio\*") do (
  for /d %%e in ("%%v\*") do (
    if exist "%%e\VC\Auxiliary\Build\vcvarsall.bat" set "VCVARS=%%e\VC\Auxiliary\Build\vcvarsall.bat"
  )
)
if not defined VCVARS (
  echo ERROR: vcvarsall.bat not found under %ProgramFiles%\Microsoft Visual Studio
  exit /b 1
)
call "%VCVARS%" x64
if errorlevel 1 exit /b %ERRORLEVEL%
echo === cmake --build --preset windows-x64-release (engine + plugin_host + direct tests) ===
cmake --build --preset windows-x64-release --target auradsp_engine auradsp_plugin_host test_plugin_direct test_plugin_chain
set RC=%ERRORLEVEL%
echo BUILD_EXIT_CODE=%RC%
exit /b %RC%
