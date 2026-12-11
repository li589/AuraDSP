@echo off
REM Thin entry kept for stable command lines (M5 platform grouping).
call "%~dp0..\build\windows\run_smoke_relevant.bat" %*
exit /b %ERRORLEVEL%
