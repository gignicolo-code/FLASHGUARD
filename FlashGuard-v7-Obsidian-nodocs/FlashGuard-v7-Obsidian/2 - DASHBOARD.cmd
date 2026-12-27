@echo off
setlocal EnableExtensions
title FlashGuard v7 Obsidian - Dashboard
set "FG_SCRIPT=%~dp0flashguard.ps1"
if not exist "%FG_SCRIPT%" (
    echo [ERRORE] File mancante: "%FG_SCRIPT%"
    echo Copia flashguard.ps1 in questa stessa cartella e riprova.
    pause
    exit /b 1
)
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
net session >nul 2>&1
if errorlevel 1 goto elevate
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%FG_SCRIPT%" live -Apply
set "RC=%errorlevel%"
if %RC% neq 0 (
    echo.
    echo [AVVISO] Uscita con codice %RC%.
    pause
)
exit /b %RC%

:elevate
set "FG_SELF=%~f0"
"%PS_EXE%" -NoProfile -Command "try { Start-Process -FilePath 'cmd.exe' -Verb RunAs -ArgumentList @('/c',([char]34 + [char]34 + $env:FG_SELF + [char]34 + [char]34)) -ErrorAction Stop } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 pause
exit /b %errorlevel%
