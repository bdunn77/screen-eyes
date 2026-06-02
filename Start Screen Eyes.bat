@echo off
title Screen Eyes - Blue Light Filter

echo ============================================
echo   Screen Eyes - Blue Light Filter
echo ============================================
echo.
echo For a silent launch (no terminal windows), use:
echo   Start Screen Eyes.vbs
echo.
echo Starting Screen Eyes...

powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0ScreenEyes.ps1"

pause
