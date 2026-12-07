<#
.SYNOPSIS
    Restore-Sogou - 从 SogouPurifierBackup 备份一键无损还原搜狗输入法（兼容 PS 5.1 / PS 7+）
#>
[CmdletBinding()]
param(
    [string]$UserProfilePath = ''
)

$ErrorActionPreference = 'Continue'

if ([string]::IsNullOrWhiteSpace($UserProfilePath)) {
    $UserProfilePath = $env:USERPROFILE
    try {
        $csUser = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
        if ($csUser) {
            $shortName = ($csUser -split '\\')[-1]
            $cand = Join-Path (Split-Path -Parent $env:USERPROFILE) $shortName
            if (Test-Path (Join-Path $cand 'AppData\LocalLow\SogouPY')) {
                $UserProfilePath = $cand
            }
        }
    } catch {}
}

$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $shellExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    Start-Process -FilePath $shellExe -Verb RunAs -ArgumentList @('-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-UserProfilePath', "`"$UserProfilePath`"")
    exit 0
}

$backupRoot = Join-Path $env:ProgramData 'SogouPurifierBackup'
$latest = Get-ChildItem -LiteralPath $backupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
if (-not $latest) {
    Write-Host "[!] 未找到备份目录 $backupRoot（若当时使用了 -Purge 物理删除模式，可直接重装官方包还原）。" -ForegroundColor Red
    exit 1
}

# 探测安装目录与版本目录
$sgRoot = $null; $sgVer = $null
foreach ($rp in @('HKLM:\SOFTWARE\WOW6432Node\SogouInput', 'HKLM:\SOFTWARE\SogouInput')) {
    if (Test-Path $rp) {
        $p = Get-ItemProperty -Path $rp -ErrorAction SilentlyContinue
        if ($p.'(default)') { $sgRoot = $p.'(default)' }
        if ($p.Version)     { $sgVer  = $p.Version }
        if ($sgRoot) { break }
    }
}
if (-not $sgRoot) { $sgRoot = 'C:\Program Files (x86)\SogouInput' }
$sgVerDir = if ($sgVer -and (Test-Path (Join-Path $sgRoot $sgVer))) { Join-Path $sgRoot $sgVer } else {
    (Get-ChildItem -LiteralPath $sgRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } | Sort-Object Name -Descending | Select-Object -First 1).FullName
}
$sgComp   = Join-Path $sgRoot 'Components'
$sgExeDir = Join-Path $sgRoot 'SogouExe'
$pdRoot   = Join-Path $env:ProgramData 'SogouInput'
$llRoot      = Join-Path $UserProfilePath 'AppData\LocalLow\SogouPY'
$llUsersRoot = Join-Path $UserProfilePath 'AppData\LocalLow\SogouPY.users'

Write-Host "[*] 正在从备份还原: $($latest.FullName)" -ForegroundColor Cyan

# 解锁顶层写保护
foreach ($lockDir in @($sgComp, $sgExeDir, $sgVerDir, $pdRoot)) {
    if ($lockDir -and (Test-Path -LiteralPath $lockDir)) {
        & icacls $lockDir /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null
    }
}

function Restore-FolderContents {
    param([string]$BackupSub, [string]$TargetBase)
    if (-not (Test-Path -LiteralPath $BackupSub) -or -not $TargetBase) { return }
    Get-ChildItem -LiteralPath $BackupSub -Force -ErrorAction SilentlyContinue | ForEach-Object {
        $dst = Join-Path $TargetBase $_.Name
        if (Test-Path -LiteralPath $dst) {
            & icacls $dst /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null
            if ($_.PSIsContainer) {
                Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        Move-Item -LiteralPath $_.FullName -Destination $dst -Force -ErrorAction SilentlyContinue
        Write-Host "    [+] 已还原: $dst" -ForegroundColor Green
    }
}

Restore-FolderContents -BackupSub (Join-Path $latest.FullName 'Components')  -TargetBase $sgComp
Restore-FolderContents -BackupSub (Join-Path $latest.FullName 'VersionDir')  -TargetBase $sgVerDir
Restore-FolderContents -BackupSub (Join-Path $latest.FullName 'SogouExe')    -TargetBase $sgExeDir
Restore-FolderContents -BackupSub (Join-Path $latest.FullName 'ProgramData') -TargetBase $pdRoot

foreach ($sub in @('models\gen_f2_v1_g1', 'Popup')) {
    $src = Join-Path $latest.FullName "LocalLow\$sub"
    $dst = Join-Path $llRoot $sub
    if (Test-Path -LiteralPath $src) {
        if (Test-Path -LiteralPath $dst) {
            & icacls $dst /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null
            Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue
        }
        Move-Item -LiteralPath $src -Destination $dst -Force -ErrorAction SilentlyContinue
        Write-Host "    [+] 已还原: $dst" -ForegroundColor Green
    }
}

# 解锁并还原 SogouPY.users\<uid> 下的模型与组件目录
if (Test-Path -LiteralPath $llUsersRoot) {
    Get-ChildItem -LiteralPath $llUsersRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $uidName = $_.Name
        $uidPath = $_.FullName
        foreach ($sub in @('models\gen_f2_v1_g1', 'Components\Picface', 'Popup')) {
            $dst = Join-Path $uidPath $sub
            if (Test-Path -LiteralPath $dst) {
                & icacls $dst /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null
            }
            $src = Join-Path $latest.FullName "LocalLowUsers\$uidName\$sub"
            if (Test-Path -LiteralPath $src) {
                if (Test-Path -LiteralPath $dst) {
                    Remove-Item -LiteralPath $dst -Recurse -Force -ErrorAction SilentlyContinue
                }
                Move-Item -LiteralPath $src -Destination $dst -Force -ErrorAction SilentlyContinue
                Write-Host "    [+] 已还原: $dst" -ForegroundColor Green
            }
        }
    }
}

# 还原用户配置与注册表
$userBk = Join-Path $latest.FullName 'UserConfig'
if (Test-Path -LiteralPath (Join-Path $userBk 'env.ini')) {
    Copy-Item -LiteralPath (Join-Path $userBk 'env.ini') -Destination (Join-Path $llRoot 'env.ini') -Force
}
if (Test-Path -LiteralPath $userBk) {
    Get-ChildItem -LiteralPath $userBk -Directory -Filter 'users_*' -ErrorAction SilentlyContinue | ForEach-Object {
        $uid = $_.Name -replace '^users_', ''
        $srcU = Join-Path $_.FullName 'env.ini'
        $dstU = Join-Path (Join-Path $llUsersRoot $uid) 'env.ini'
        if ((Test-Path -LiteralPath $srcU) -and (Test-Path -LiteralPath (Split-Path -Parent $dstU))) {
            Copy-Item -LiteralPath $srcU -Destination $dstU -Force
        }
    }
}
if (Test-Path -LiteralPath (Join-Path $userBk 'ComponentConfig.ini')) {
    $cc = Join-Path $llRoot 'Components\ComponentConfig.ini'
    if (Test-Path -LiteralPath $cc) { (Get-Item -LiteralPath $cc -Force).IsReadOnly = $false }
    Copy-Item -LiteralPath (Join-Path $userBk 'ComponentConfig.ini') -Destination $cc -Force
}
if (Test-Path -LiteralPath (Join-Path $userBk 'HKCU-SogouInput.reg')) {
    & reg import (Join-Path $userBk 'HKCU-SogouInput.reg') 2>$null | Out-Null
}
$regBk = Join-Path $latest.FullName 'reg'
if (Test-Path -LiteralPath $regBk) {
    Get-ChildItem -LiteralPath $regBk -Filter '*.reg' | ForEach-Object {
        & reg import $_.FullName 2>$null | Out-Null
        Write-Host "    [+] 已导入注册表: $($_.Name)" -ForegroundColor Green
    }
}

# 清除防火墙规则并恢复 SogouSvc
foreach ($rule in @('SogouPurifier-Block-SGTool', 'SogouPurifier-Block-ImeBroker32', 'SogouPurifier-Block-ImeBroker64')) {
    Remove-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue
}
if (Get-Service -Name 'SogouSvc' -ErrorAction SilentlyContinue) {
    Set-Service -Name 'SogouSvc' -StartupType Manual -ErrorAction SilentlyContinue
}

Write-Host "`n[完成] 搜狗输入法已还原，重启电脑后完全恢复原样。" -ForegroundColor Cyan
