@echo off
chcp 65001 >nul
title pstack Skills Sync (Antigravity + Codex)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0sync-skills.ps1"
set "EXIT_CODE=%ERRORLEVEL%"
echo.
if not "%~1"=="--no-pause" pause
exit /b %EXIT_CODE%
