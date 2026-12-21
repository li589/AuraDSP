@echo off
REM 路径不写死：仓库根由 %~dp0 推导；Python 取 PYTHON 环境变量，否则走 PATH
REM（ENVCFG-1：工具位置只在 toolchain.json / toolchain.local.json 登记）。
setlocal
for %%i in ("%~dp0..\..\..") do set "REPO=%%~fi"
if not defined PYTHON set "PYTHON=python"
cd /d "%REPO%"
echo === smoke_plugin_host_process.py ===
"%PYTHON%" test\smoke\smoke_plugin_host_process.py
set RC=%ERRORLEVEL%
echo EXIT_PROCESS=%RC%
exit /b %RC%
