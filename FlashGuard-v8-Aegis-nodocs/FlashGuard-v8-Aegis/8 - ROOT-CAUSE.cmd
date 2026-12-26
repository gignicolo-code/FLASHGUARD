@echo off
setlocal EnableExtensions
chcp 65001 >nul
title FlashGuard v8 Aegis - Root-Cause Hunter 360

set "FG_SCRIPT=%~dp0flashguard.ps1"
if not exist "%FG_SCRIPT%" set "FG_SCRIPT=%ProgramData%\FlashGuard\flashguard.ps1"
if not exist "%FG_SCRIPT%" (
    echo [ERRORE] flashguard.ps1 non trovato.
    pause
    exit /b 1
)
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo [INFO] Richiesta privilegi Amministratore...
    "%PS_EXE%" -NoProfile -Command "try { $p = Start-Process -FilePath $env:PS_EXE -Verb RunAs -Wait -PassThru -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File ' + [char]34 + $env:FG_SCRIPT + [char]34 + ' -Action rootcause'); exit $p.ExitCode } catch { Write-Host $_.Exception.Message; exit 1 }"
    exit /b %errorLevel%
)

"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%FG_SCRIPT%" -Action rootcause
set "RC=%errorLevel%"
echo.
pause
exit /b %RC%
