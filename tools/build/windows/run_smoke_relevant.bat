@echo off
REM Thin compatibility wrapper: implementation moved to installer\build\windows\run_smoke_relevant.bat
call "%~dp0..\..\..\installer\build\windows\run_smoke_relevant.bat" %*
exit /b %ERRORLEVEL%
