@echo off
REM Thin compatibility wrapper: implementation moved to installer\build\windows\build_host_x86.bat
call "%~dp0..\..\..\installer\build\windows\build_host_x86.bat" %*
exit /b %ERRORLEVEL%
