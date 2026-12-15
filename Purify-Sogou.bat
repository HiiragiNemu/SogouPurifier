@echo off
setlocal
title SogouPurifier - Pure Open-Source Sogou IME Debloater

set "PS_CMD=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
where pwsh.exe >nul 2>&1 && set "PS_CMD=pwsh.exe"

if not "%~1"=="" (
    "%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Purify-Sogou.ps1" %*
    exit /b %errorlevel%
)

"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Menu-Sogou.ps1"
exit /b %errorlevel%
