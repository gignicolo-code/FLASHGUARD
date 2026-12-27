@echo off
setlocal EnableExtensions
title FlashGuard v7 Obsidian - Annulla Ultima
set "FG_SCRIPT=%~dp0flashguard.ps1"
if not exist "%FG_SCRIPT%" (
    echo [ERRORE] File mancante: "%FG_SCRIPT%"
    echo Copia flashguard.ps1 in questa stessa cartella e riprova.
    pause
    exit /b 1
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%FG_SCRIPT%" undo
set "RC=%errorlevel%"
echo.
pause
exit /b %RC%
