@echo off
setlocal EnableExtensions
chcp 65001 >nul
title FlashGuard v8 Aegis - Annulla Ultima

set "FG_SCRIPT=%~dp0flashguard.ps1"
if not exist "%FG_SCRIPT%" set "FG_SCRIPT=%ProgramData%\FlashGuard\flashguard.ps1"
if not exist "%FG_SCRIPT%" (
    echo [ERRORE] flashguard.ps1 non trovato.
    pause
    exit /b 1
)
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%FG_SCRIPT%" -Action restore
set "RC=%errorLevel%"
echo.
pause
exit /b %RC%
