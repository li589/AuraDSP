@echo off
REM Thin compatibility wrapper: implementation moved to installer\build\windows\out_build_engine.bat
call "%~dp0..\..\..\installer\build\windows\out_build_engine.bat" %*
exit /b %ERRORLEVEL%
