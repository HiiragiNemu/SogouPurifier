@echo off
chcp 65001 >nul
setlocal
title SogouPurifier - 搜狗输入法一键净化工具

set "PS_CMD=powershell.exe"
where pwsh.exe >nul 2>&1 && set "PS_CMD=pwsh.exe"

:MENU
cls
echo ==================================================================
echo   SogouPurifier - 搜狗输入法一键净化工具 (纯开源脚本 / 零二进制)
echo ==================================================================
echo.
echo   [1] 标准净化 (推荐)  -- 移除 ~1.6GB AI/广告/注入组件，保留个人词库与词库同步，先备份可还原
echo   [2] 彻底物理清除     -- 同上，但直接物理删除不留 1.6GB 备份（保留个人词库与词库同步）
echo   [3] 纯离线物理清除   -- 物理彻底清除 + 防火墙断网（完全零联网，不保留云同步）
echo   [4] 仅体检扫描       -- 纯只读检查当前搜狗垃圾体积、DLL 注入与同步状态
echo   [5] 仅预览清理列表   -- DryRun 模式，只展示会删什么，不做任何修改
echo   [6] 一键无损还原     -- 从标准净化的备份恢复搜狗输入法原样
echo   [0] 退出
echo.
set /p "CHOICE=请输入选项编号并回车 [1/2/3/4/5/6/0]: "

if "%CHOICE%"=="1" goto RUN_STD
if "%CHOICE%"=="2" goto RUN_PURGE
if "%CHOICE%"=="3" goto RUN_OFFLINE
if "%CHOICE%"=="4" goto RUN_AUDIT
if "%CHOICE%"=="5" goto RUN_DRY
if "%CHOICE%"=="6" goto RUN_RESTORE
if "%CHOICE%"=="0" exit /b 0
goto MENU

:RUN_STD
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Purify-Sogou.ps1"
pause
goto MENU

:RUN_PURGE
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Purify-Sogou.ps1" -Purge
pause
goto MENU

:RUN_OFFLINE
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Purify-Sogou.ps1" -Purge -OfflineMode
pause
goto MENU

:RUN_AUDIT
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Audit-Sogou.ps1"
pause
goto MENU

:RUN_DRY
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Purify-Sogou.ps1" -DryRun
pause
goto MENU

:RUN_RESTORE
"%PS_CMD%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Restore-Sogou.ps1"
pause
goto MENU
