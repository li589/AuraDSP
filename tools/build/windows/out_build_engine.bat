@echo off
REM Incremental rebuild via root preset: engine + plugin host + direct/chain test exes.
REM 路径不写死：仓库根由 %~dp0 推导；VS 工具链用 %ProgramFiles% 定位
REM（版本/版次仍是钉死的约定，见 AGENT.md 的工具链登记口径）。
setlocal
for %%i in ("%~dp0..\..\..") do set "REPO=%%~fi"
cd /d "%REPO%"
call "%ProgramFiles%\Microsoft Visual Studio\18\Community\VC\Auxiliary\Build\vcvarsall.bat" x64
echo === cmake --build --preset windows-x64-release (engine + plugin_host + direct tests) ===
cmake --build --preset windows-x64-release --target auradsp_engine auradsp_plugin_host test_plugin_direct test_plugin_chain
set RC=%ERRORLEVEL%
echo BUILD_EXIT_CODE=%RC%
exit /b %RC%
