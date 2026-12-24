@echo off
REM Thin compatibility wrapper: implementation moved to installer\build\windows\run_smoke_process.bat
call "%~dp0..\..\..\installer\build\windows\run_smoke_process.bat" %*
exit /b %ERRORLEVEL%
