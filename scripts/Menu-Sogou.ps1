<#
.SYNOPSIS
    SogouPurifier 交互式图形菜单（兼容 Windows PowerShell 5.1 与 PowerShell 7+，零代码页乱码）
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
try { [Console]::Title = 'SogouPurifier - 搜狗输入法一键净化工具' } catch {}

$scriptDir  = $PSScriptRoot
$purifyPs1  = Join-Path $scriptDir 'Purify-Sogou.ps1'
$auditPs1   = Join-Path $scriptDir 'Audit-Sogou.ps1'
$restorePs1 = Join-Path $scriptDir 'Restore-Sogou.ps1'

function Wait-KeyContinue {
    Write-Host ''
    [void](Read-Host '按回车键返回主菜单')
}

while ($true) {
    Clear-Host
    Write-Host '========================================================================' -ForegroundColor Cyan
    Write-Host '  SogouPurifier - 搜狗输入法一键净化工具 (纯开源脚本 / 零闭源二进制)' -ForegroundColor White
    Write-Host '========================================================================' -ForegroundColor Cyan
    Write-Host ''
    Write-Host '  [1] 标准净化 (推荐)  -- 移除 ~1.6-2.3GB AI/广告/注入组件，保留个人词库与同步，先备份可还原' -ForegroundColor Green
    Write-Host '  [2] 彻底物理清除     -- 同上，但直接物理删除不留备份（保留个人词库与账号词库同步）' -ForegroundColor White
    Write-Host '  [3] 纯离线物理清除   -- 物理彻底清除 + 防火墙断网（完全零联网，不保留云同步）' -ForegroundColor White
    Write-Host '  [4] 仅体检扫描       -- 纯只读检查当前搜狗垃圾体积、DLL 注入与同步状态（无需管理员）' -ForegroundColor Cyan
    Write-Host '  [5] 仅预览清理列表   -- DryRun 模式，只展示会清理什么，不做任何修改（无需管理员）' -ForegroundColor Yellow
    Write-Host '  [6] 一键无损还原     -- 从标准净化的备份恢复搜狗输入法原样' -ForegroundColor Gray
    Write-Host '  [7] 仅解除防写锁     -- 解除全部目录写保护（用于准备覆盖重装官方版或正常卸载）' -ForegroundColor Gray
    Write-Host '  [0] 退出' -ForegroundColor DarkGray
    Write-Host ''
    $choice = (Read-Host '请输入选项编号并回车 [1/2/3/4/5/6/7/0]').Trim()

    switch ($choice) {
        '1' { & $purifyPs1; Wait-KeyContinue }
        '2' { & $purifyPs1 -Purge; Wait-KeyContinue }
        '3' { & $purifyPs1 -Purge -OfflineMode; Wait-KeyContinue }
        '4' { & $auditPs1; Wait-KeyContinue }
        '5' { & $purifyPs1 -DryRun; Wait-KeyContinue }
        '6' { & $restorePs1; Wait-KeyContinue }
        '7' { & $restorePs1 -UnlockOnly; Wait-KeyContinue }
        '0' { exit 0 }
        default {
            Write-Host "[!] 无效选项: $choice" -ForegroundColor Yellow
            Start-Sleep -Milliseconds 800
        }
    }
}
