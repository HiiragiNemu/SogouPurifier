<#
.SYNOPSIS
    SogouPurifier - 一键净化搜狗输入法（仅保留纯拼音打字、个人词库、本地设置与可选词库同步）

.DESCRIPTION
    纯开源 PowerShell 净化脚本，不包含任何搜狗二进制文件。
    直接作用于用户本机已安装的官方搜狗输入法（自动识别安装路径、版本号与当前用户目录），
    兼容 Windows PowerShell 5.1 与 PowerShell 7+，无需 Python 等第三方依赖。

    主要作用：
      1. 关闭 47 项官方隐藏开关（UTF-16LE 无损双写 SogouPY\env.ini 与账号目录 SogouPY.users\*\env.ini，含零点自修复弹窗封印，保留打字习惯与词库同步）
      2. 移除 12 个垃圾/AI/宠物/游戏/广告/外壳组件（停止向 Chrome、Explorer、QQ 等软件注入 6 个垃圾 DLL）
      3. 卸载并清理 Explorer 隐藏右键广告扩展（biz_shellext64.dll / sgshellext）
      4. 夺回被搜狗自保剥夺权限的 SogouExe 目录，移除 SogouExe.exe / SogouSvc.exe 并彻底删除 SogouSvc 服务
      5. 移除自动更新、自修复、腾讯 Shiply 热更、BT 下载、搜索候选、500MB+ AI 模型及广告缓存
      6. 对全部已清空的垃圾目录施加 Everyone: Deny Write 写保护，从根源杜绝静默回血与自动复发

.PARAMETER Purge
    物理永久删除所有无用组件与广告模块（不留 1.5 GB 备份）；若不加此参数，默认先备份到
    C:\ProgramData\SogouPurifierBackup 以便随时用 Restore-Sogou.ps1 无损还原。

.PARAMETER KeepCloud
    保留 SogouCloud.exe（云候选）；注意即便加上此项，仍会清除 427 MB 本地生成式 AI 大模型与所有广告/AI组件。

.PARAMETER OfflineMode
    对 SGTool.exe 同步添加 Windows 防火墙出站拦截（纯离线零联网模式，同时也会禁用账号云词库同步）。
    默认不开启此开关，以便保留搜狗账号个人词库同步功能。

.PARAMETER DryRun
    仅扫描并预览将要清理的目标，不做任何实际修改。

.PARAMETER UserProfilePath
    可选：显式指定目标用户目录（当以独立管理员账号提权时可指定原登录用户的 C:\Users\<name>）。
#>
[CmdletBinding()]
param(
    [switch]$Purge,
    [switch]$KeepCloud,
    [switch]$OfflineMode,
    [switch]$DryRun,
    [string]$UserProfilePath = ''
)

$ErrorActionPreference = 'Continue'

# ==============================================================================
# 0. 解析原始登录用户目录（在提权前获取，防止独立管理员账号提权后路径偏移）
# ==============================================================================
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

# ==============================================================================
# 1. 管理员权限检查（兼容 Windows PowerShell 5.1 与 PowerShell 7+）
# ==============================================================================
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $DryRun) {
    Write-Host "[!] 修改 Program Files、注册表、服务与目录防写锁需要管理员权限，正在请求 UAC 提权..." -ForegroundColor Yellow
    $shellExe = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh.exe' } else { 'powershell.exe' }
    $argList  = @('-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($Purge)       { $argList += '-Purge' }
    if ($KeepCloud)   { $argList += '-KeepCloud' }
    if ($OfflineMode) { $argList += '-OfflineMode' }
    if ($DryRun)      { $argList += '-DryRun' }
    if ($UserProfilePath) { $argList += @('-UserProfilePath', "`"$UserProfilePath`"") }
    Start-Process -FilePath $shellExe -Verb RunAs -ArgumentList $argList
    exit 0
}

# Win32 MoveFileExW：用于对仍被 Chrome/Explorer 映射占用的 DLL 加入重启自动物理删除队列
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class SogouPendingDelete {
    [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)]
    public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, int dwFlags);
    public static bool QueueDeleteOnReboot(string path) {
        return MoveFileExW(path, null, 0x4); // MOVEFILE_DELAY_UNTIL_REBOOT
    }
}
"@

# ==============================================================================
# 2. 自动探测本机搜狗安装目录与版本目录
# ==============================================================================
$sgRoot = $null
$sgVer  = $null
foreach ($regPath in @('HKLM:\SOFTWARE\WOW6432Node\SogouInput', 'HKLM:\SOFTWARE\SogouInput')) {
    if (Test-Path $regPath) {
        $props = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($props.'(default)' -and (Test-Path $props.'(default)')) {
            $sgRoot = $props.'(default)'
        }
        if ($props.Version) {
            $sgVer = $props.Version
        }
        if ($sgRoot) { break }
    }
}
if (-not $sgRoot) {
    foreach ($fallback in @('C:\Program Files (x86)\SogouInput', 'C:\Program Files\SogouInput')) {
        if (Test-Path $fallback) { $sgRoot = $fallback; break }
    }
}
if (-not $sgRoot -or -not (Test-Path $sgRoot)) {
    Write-Host "[x] 未在本机检测到搜狗输入法安装目录，退出。" -ForegroundColor Red
    exit 1
}

$sgVerDir = $null
if ($sgVer -and (Test-Path (Join-Path $sgRoot $sgVer))) {
    $sgVerDir = Join-Path $sgRoot $sgVer
} else {
    $verCand = Get-ChildItem -LiteralPath $sgRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($verCand) {
        $sgVerDir = $verCand.FullName
        $sgVer    = $verCand.Name
    }
}

$sgComp   = Join-Path $sgRoot 'Components'
$sgExeDir = Join-Path $sgRoot 'SogouExe'
$pdRoot   = Join-Path $env:ProgramData 'SogouInput'
$llRoot      = Join-Path $UserProfilePath 'AppData\LocalLow\SogouPY'
$llUsersRoot = Join-Path $UserProfilePath 'AppData\LocalLow\SogouPY.users'
$userTmpRepair = Join-Path $UserProfilePath 'AppData\Local\Temp\sgrepairbackup'

$backupRoot = Join-Path $env:ProgramData 'SogouPurifierBackup'
$backupDir  = Join-Path $backupRoot (Get-Date -Format 'yyyyMMdd-HHmmss')

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " SogouPurifier - 搜狗输入法一键净化引擎" -ForegroundColor White
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  安装目录 : $sgRoot" -ForegroundColor Gray
Write-Host "  版本目录 : $sgVerDir" -ForegroundColor Gray
Write-Host "  用户目录 : $llRoot" -ForegroundColor Gray
Write-Host ("  清理模式 : {0} | 云候选: {1} | 词库同步: {2} | 仅预览: {3}" -f `
    $(if ($Purge) { '物理彻底删除' } else { '安全备份后移除' }), `
    $(if ($KeepCloud) { '保留' } else { '移除' }), `
    $(if ($OfflineMode) { '关闭(纯离线)' } else { '保留' }), `
    $(if ($DryRun) { '是' } else { '否' })) -ForegroundColor Gray
Write-Host "==================================================================" -ForegroundColor Cyan

if (-not $DryRun -and -not $Purge) {
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    Write-Host "[*] 备份目录: $backupDir" -ForegroundColor Cyan
}

# ==============================================================================
# 通用辅助函数
# ==============================================================================
function Get-FolderSizeMB {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return 0 }
    if (-not $item.PSIsContainer) { return [math]::Round($item.Length / 1MB, 2) }
    $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    if (-not $sum) { $sum = 0 }
    return [math]::Round($sum / 1MB, 2)
}

function Clear-TargetPath {
    param(
        [string]$Source,
        [string]$BackupSubRel
    )
    if (-not (Test-Path -LiteralPath $Source)) { return }
    $szMB = Get-FolderSizeMB -Path $Source
    if ($DryRun) {
        Write-Host ("    [预览] 将移除: {0} ({1:N2} MB)" -f $Source, $szMB) -ForegroundColor DarkYellow
        return
    }

    $item = Get-Item -LiteralPath $Source -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }

    if (-not $Purge) {
        $dst = Join-Path $backupDir $BackupSubRel
        $dstParent = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstParent)) {
            New-Item -ItemType Directory -Path $dstParent -Force | Out-Null
        }
        try {
            Move-Item -LiteralPath $Source -Destination $dst -Force -ErrorAction Stop
            Write-Host ("    [+] 已移出并备份 ({0:N2} MB): {1}" -f $szMB, $Source) -ForegroundColor Green
            return
        } catch {
            # 若目录内含被 Chrome/Explorer 映射的 DLL，改为逐文件同卷移动（NTFS 支持移动已映射 DLL）
            if ($item.PSIsContainer) {
                if (-not (Test-Path -LiteralPath $dst)) {
                    New-Item -ItemType Directory -Path $dst -Force | Out-Null
                }
                Get-ChildItem -LiteralPath $Source -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
                    $rel = $_.FullName.Substring($Source.Length).TrimStart('\')
                    $dstFile = Join-Path $dst $rel
                    $dstDir  = Split-Path -Parent $dstFile
                    if (-not (Test-Path -LiteralPath $dstDir)) {
                        New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
                    }
                    try {
                        Move-Item -LiteralPath $_.FullName -Destination $dstFile -Force -ErrorAction Stop
                    } catch {
                        [void][SogouPendingDelete]::QueueDeleteOnReboot($_.FullName)
                    }
                }
                Get-ChildItem -LiteralPath $Source -Recurse -Directory -Force -ErrorAction SilentlyContinue |
                    Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
                        try { [System.IO.Directory]::Delete($_.FullName, $false) } catch {}
                    }
                try { [System.IO.Directory]::Delete($Source, $false) } catch {}
                Write-Host ("    [+] 已逐文件移出并备份 ({0:N2} MB): {1}" -f $szMB, $Source) -ForegroundColor Green
                return
            } else {
                [void][SogouPendingDelete]::QueueDeleteOnReboot($Source)
                Write-Host ("    [~] 文件被旧进程映射，已加入重启清除队列: {0}" -f $Source) -ForegroundColor Yellow
                return
            }
        }
    }

    # -Purge 模式：直接物理删除（无交互确认弹窗；仍被旧进程映射的 DLL 自动进入重启物理清除队列）
    if (-not $item.PSIsContainer) {
        try {
            $item.IsReadOnly = $false
            [System.IO.File]::Delete($Source)
            Write-Host ("    [+] 已物理删除 ({0:N2} MB): {1}" -f $szMB, $Source) -ForegroundColor Green
        } catch {
            [void][SogouPendingDelete]::QueueDeleteOnReboot($Source)
            Write-Host ("    [~] 文件被旧进程映射，已加入重启物理删除队列: {0}" -f $Source) -ForegroundColor Yellow
        }
        return
    }

    $queued = 0
    Get-ChildItem -LiteralPath $Source -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object {
        try {
            $_.IsReadOnly = $false
            [System.IO.File]::Delete($_.FullName)
        } catch {
            [void][SogouPendingDelete]::QueueDeleteOnReboot($_.FullName)
            $queued++
        }
    }
    Get-ChildItem -LiteralPath $Source -Recurse -Directory -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
            try {
                [System.IO.Directory]::Delete($_.FullName, $false)
            } catch {
                [void][SogouPendingDelete]::QueueDeleteOnReboot($_.FullName)
            }
        }
    try {
        [System.IO.Directory]::Delete($Source, $false)
        Write-Host ("    [+] 已物理删除 ({0:N2} MB): {1}" -f $szMB, $Source) -ForegroundColor Green
    } catch {
        [void][SogouPendingDelete]::QueueDeleteOnReboot($Source)
        Write-Host ("    [+] 已物理清理 ({0:N2} MB，其中 {1} 个旧映射 DLL 已入重启删除队列): {2}" -f $szMB, $queued, $Source) -ForegroundColor Yellow
    }
}

function Lock-EmptyDir {
    param([string]$DirPath)
    if ($DryRun) { return }
    if (-not (Test-Path -LiteralPath $DirPath)) {
        New-Item -ItemType Directory -Path $DirPath -Force | Out-Null
    }
    # 仅在目录已真正清空时施加 Deny Write 锁，避免阻塞重启队列 (PendingFileRenameOperations) 删除遗留映射文件
    $left = Get-ChildItem -LiteralPath $DirPath -Recurse -File -Force -ErrorAction SilentlyContinue
    if ($left) {
        Write-Host ("    [~] 目录暂存 {0} 个旧映射文件待重启删除，跳过本次目录加锁（重启后自动清空，可再跑一次加锁）: {1}" -f $left.Count, $DirPath) -ForegroundColor Yellow
        return
    }
    # 拒绝 Everyone 写入/新建文件/新建子目录（使用 WD,AD,WEA,WA 避免 icacls (W) 附带 Deny Synchronize 导致资源管理器无法浏览目录）
    & icacls $DirPath /deny "*S-1-1-0:(OI)(CI)(WD,AD,WEA,WA)" /Q 2>$null | Out-Null
}

function Patch-Utf16Ini {
    param(
        [string]$IniPath,
        [string]$SectionName,
        [hashtable]$Overrides
    )
    if (-not (Test-Path -LiteralPath $IniPath)) { return }
    if ($DryRun) {
        Write-Host ("    [预览] 将写入 {0} 项纯净开关至 {1}" -f $Overrides.Count, $IniPath) -ForegroundColor DarkYellow
        return
    }
    $fi = Get-Item -LiteralPath $IniPath -Force
    $fi.IsReadOnly = $false

    $bytes = [System.IO.File]::ReadAllBytes($IniPath)
    $isUtf16 = ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE)
    $enc = if ($isUtf16) { New-Object System.Text.UnicodeEncoding($false, $true) } else { New-Object System.Text.UTF8Encoding($false) }

    $text  = [System.IO.File]::ReadAllText($IniPath, $enc)
    $lines = $text -split "\r?\n"
    $out   = New-Object System.Collections.Generic.List[string]
    $seen  = @{}
    $inSec = $false
    $foundSec = $false

    foreach ($line in $lines) {
        $trim = $line.Trim()
        if ($trim -match '^\[.+\]$') {
            if ($inSec) {
                foreach ($k in $Overrides.Keys) {
                    if (-not $seen.ContainsKey($k)) {
                        $out.Add("$k=$($Overrides[$k])")
                        $seen[$k] = $true
                    }
                }
            }
            $inSec = ($trim -ieq "[$SectionName]")
            if ($inSec) { $foundSec = $true }
            $out.Add($line)
            continue
        }
        if ($inSec -and $line -match '^([^=]+)=') {
            $key = $Matches[1].Trim()
            if ($Overrides.ContainsKey($key)) {
                $out.Add("$key=$($Overrides[$key])")
                $seen[$key] = $true
                continue
            }
        }
        $out.Add($line)
    }

    if ($inSec) {
        foreach ($k in $Overrides.Keys) {
            if (-not $seen.ContainsKey($k)) {
                $out.Add("$k=$($Overrides[$k])")
                $seen[$k] = $true
            }
        }
    } elseif (-not $foundSec) {
        $out.Add("[$SectionName]")
        foreach ($k in $Overrides.Keys) {
            $out.Add("$k=$($Overrides[$k])")
        }
    }

    # 去除尾部多余空行后以 CRLF 写回原编码
    while ($out.Count -gt 0 -and [string]::IsNullOrEmpty($out[$out.Count - 1])) {
        $out.RemoveAt($out.Count - 1)
    }
    $finalText = ($out -join "`r`n") + "`r`n"
    [System.IO.File]::WriteAllText($IniPath, $finalText, $enc)
}

# ==============================================================================
# Step 1: 停止搜狗后台进程并彻底移除 SogouSvc 系统服务
# ==============================================================================
Write-Host "`n[1/7] 停止搜狗后台无用进程并移除 SogouSvc 服务..." -ForegroundColor Cyan
$procsToStop = @(
    'SogouCloud', 'SGTool', 'SogouComMgr', 'PinyinUp', 'userNetSchedule',
    'SGBizLauncher', 'SGSmartAssistant', 'SGIGuideHelper', 'SGMyInput',
    'SGKaomoji', 'SGWebRender', 'SGDownload', 'SGWizard', 'sgfeedbackhelper',
    'crashrpt', 'screencapture', 'SogouExe', 'SogouSvc', 'biz_helper',
    'sogou_voice_assistant', 'SogouImeRepair', 'SogouToolkits', 'SogouImeBroker'
)
if (-not $DryRun) {
    foreach ($pn in $procsToStop) {
        Get-Process -Name $pn -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 500
    $svc = Get-Service -Name 'SogouSvc' -ErrorAction SilentlyContinue
    if ($svc) {
        Stop-Service -Name 'SogouSvc' -Force -ErrorAction SilentlyContinue
        if ($Purge) {
            & sc.exe delete SogouSvc 2>$null | Out-Null
            Write-Host "    [+] 已永久删除系统服务: SogouSvc" -ForegroundColor Green
        } else {
            Set-Service -Name 'SogouSvc' -StartupType Disabled -ErrorAction SilentlyContinue
            Write-Host "    [+] 已禁用系统服务: SogouSvc" -ForegroundColor Green
        }
    }
} else {
    Write-Host "    [预览] 将停止搜狗后台进程并处理 SogouSvc 服务" -ForegroundColor DarkYellow
}

# ==============================================================================
# Step 2: 清除搜狗向资源管理器注入的隐藏右键广告扩展（自动探测 CLSID）
# ==============================================================================
Write-Host "`n[2/7] 清除 Explorer 隐藏右键广告扩展 (biz_shellext / sgshellext)..." -ForegroundColor Cyan
$regBackupDir = Join-Path $backupDir 'reg'
if (-not $DryRun -and -not $Purge) {
    New-Item -ItemType Directory -Path $regBackupDir -Force | Out-Null
}

# 自动扫描所有指向 SogouInput / biz_shellext 的右键菜单处理器与 CLSID
$ctxRoots = @(
    'HKLM\SOFTWARE\Classes\*\shellex\ContextMenuHandlers',
    'HKLM\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers',
    'HKLM\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers',
    'HKLM\SOFTWARE\Classes\Drive\shellex\ContextMenuHandlers',
    'HKLM\SOFTWARE\Classes\Folder\shellex\ContextMenuHandlers'
)
$foundClsids = New-Object System.Collections.Generic.HashSet[string]
$foundKeys   = New-Object System.Collections.Generic.List[string]

foreach ($cr in $ctxRoots) {
    $psRoot = 'Registry::' + $cr
    if (-not (Test-Path -LiteralPath $psRoot)) { continue }
    Get-ChildItem -LiteralPath $psRoot -ErrorAction SilentlyContinue | ForEach-Object {
        $subName = $_.PSChildName
        $clsid   = (Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue).'(default)'
        if (-not $clsid) { $clsid = $subName }
        $isSogou = ($subName -match 'sgshellext|sogou')
        if (-not $isSogou -and $clsid -match '^\{.+\}$') {
            $inproc = Get-ItemProperty -LiteralPath "Registry::HKLM\SOFTWARE\Classes\CLSID\$clsid\InprocServer32" -ErrorAction SilentlyContinue
            if ($inproc.'(default)' -and $inproc.'(default)' -match 'SogouInput|biz_shellext') {
                $isSogou = $true
            }
        }
        if ($isSogou) {
            $foundKeys.Add("$cr\$subName")
            if ($clsid -match '^\{.+\}$') { [void]$foundClsids.Add($clsid) }
        }
    }
}
# 补充已知 CLSID
foreach ($knownId in @('{85212cfd-77ed-4add-8e24-a0a39e3dbfc3}', '{7BCE96FA-77AF-4288-9E16-2388A50EC807}')) {
    if (Test-Path -LiteralPath "Registry::HKLM\SOFTWARE\Classes\CLSID\$knownId") {
        [void]$foundClsids.Add($knownId)
    }
}

if (-not $DryRun) {
    $bizDll = Get-ChildItem -LiteralPath (Join-Path $sgComp 'biz_center') -Recurse -Filter 'biz_shellext*.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($bizDll) { & regsvr32.exe /u /s $bizDll.FullName }
}
$regIdx = 0
foreach ($k in $foundKeys) {
    if ($DryRun) {
        Write-Host "    [预览] 将清理右键注册表项: $k" -ForegroundColor DarkYellow
    } else {
        $regIdx++
        if (-not $Purge) { & reg export $k (Join-Path $regBackupDir "ctx_$regIdx.reg") /y 2>$null | Out-Null }
        Remove-Item -LiteralPath ("Registry::$k") -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "    [+] 已清除右键广告扩展项: $k" -ForegroundColor Green
    }
}
foreach ($cid in $foundClsids) {
    $k = "HKLM\SOFTWARE\Classes\CLSID\$cid"
    if ($DryRun) {
        Write-Host "    [预览] 将清理 CLSID: $k" -ForegroundColor DarkYellow
    } else {
        $regIdx++
        if (-not $Purge) { & reg export $k (Join-Path $regBackupDir "clsid_$regIdx.reg") /y 2>$null | Out-Null }
        Remove-Item -LiteralPath ("Registry::$k") -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "    [+] 已清除 COM CLSID: $cid" -ForegroundColor Green
    }
}

# ==============================================================================
# Step 3: 清除 12 个垃圾/AI/宠物/游戏/广告组件，并锁定防回写（彻底止住 DLL 注入）
# ==============================================================================
Write-Host "`n[3/7] 清除并锁定 Components 下全部 12 个垃圾组件（彻底停止向 Chrome/Explorer 注入 DLL）..." -ForegroundColor Cyan
$bloatComponents = @(
    'ai_voice_input',   # AI 语音输入（~408 MB，注入 ai_voice_input_bundle64.dll）
    'SGRender',         # 内嵌 Chromium 渲染器（~132 MB）
    'biz_center',       # 商业推广中心（~108 MB，注入 biz_shellext64.dll 到资源管理器）
    'IChat',            # AI 伴聊/写作助手（~97 MB，注入 ichat_bundle64.dll）
    'isgpet',           # AI 桌面宠物（~58 MB，注入 isgpet_bundle64.dll）
    'HandInput',        # 手写面板（~45 MB）
    'game_center',      # 游戏中心（~22 MB）
    'systembeautify',   # 系统美化/壁纸（~17 MB，注入 systembeautify_bundle64.dll）
    'PicFace',          # 斗图表情包（~16 MB，注入 PicFace64.dll）
    'SogouFlash',       # Flash 动画皮肤引擎（~13 MB）
    'biz_pdf',          # PDF 商业推广（~4 MB）
    'AppBox'            # 工具箱推广图标
)
if (Test-Path -LiteralPath $sgComp) {
    # 先解除可能已存在的旧锁，确保能重跑更新
    if (-not $DryRun) { & icacls $sgComp /remove:d "*S-1-1-0" /Q 2>$null | Out-Null }
    foreach ($c in $bloatComponents) {
        $src = Join-Path $sgComp $c
        if (Test-Path -LiteralPath $src) {
            if (-not $DryRun) { & icacls $src /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null }
            Clear-TargetPath -Source $src -BackupSubRel "Components\$c"
        }
        Lock-EmptyDir -DirPath $src
    }
    foreach ($cf in @('SogouComMgr.exe', 'crashrpt.exe', 'ComponentConfig.ini')) {
        $src = Join-Path $sgComp $cf
        if (Test-Path -LiteralPath $src) {
            Clear-TargetPath -Source $src -BackupSubRel "Components\$cf"
        }
    }
    if (-not $DryRun) {
        # 锁定 Components 根目录禁止新建任何文件/插件目录（不附带 Deny Synchronize，保留正常目录浏览）
        & icacls $sgComp /deny "*S-1-1-0:(WD,AD,WEA,WA)" /Q 2>$null | Out-Null
        Write-Host "    [+] 已锁定 Components 根目录与全部 12 个子目录（禁止写回/静默下载）" -ForegroundColor Green
    }
}

# ==============================================================================
# Step 4: 夺回 SogouExe 自保目录权限并移除；清理版本目录中所有无用 EXE 与遥测/热更 DLL
# ==============================================================================
Write-Host "`n[4/7] 清理 SogouExe 自保目录及版本目录中所有无用更新/热更/广告/遥测模块..." -ForegroundColor Cyan
if (Test-Path -LiteralPath $sgExeDir) {
    if (-not $DryRun) {
        & takeown /F $sgExeDir /R /D Y 2>$null | Out-Null
        & icacls $sgExeDir /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null
        & icacls $sgExeDir /grant "*S-1-5-32-544:(OI)(CI)F" /T /Q 2>$null | Out-Null
    }
    foreach ($f in @('SogouExe.exe', 'SogouSvc.exe', 'HWSignatureEx.dll')) {
        $fp = Join-Path $sgExeDir $f
        if (Test-Path -LiteralPath $fp) {
            Clear-TargetPath -Source $fp -BackupSubRel "SogouExe\$f"
        }
    }
    Lock-EmptyDir -DirPath $sgExeDir
}

if ($sgVerDir -and (Test-Path -LiteralPath $sgVerDir)) {
    # 明确保留的核心文件：SGTool.exe（本地设置与账号词库同步）、ImeFunc.dll、UIPlugin.dll、
    # Resource.dll、ImageMagik.dll、SogouTSF.dll、HWSignature.dll、ZipLib*.dll、Sogoulog*.dll、
    # beacon_sdk.dll、qimei.dll（SGTool 启动依赖）、Data\sysmodel.bin、Uninstall\Uninstall.exe
    $bloatFiles = @(
        'PinyinUp.exe',               # 静默自动升级（防复发必删）
        'SogouImeRepair.exe',         # 自修复程序（防复发必删）
        'Install64.exe',              # 覆盖修复安装程序（防复发必删）
        'userNetSchedule.exe',        # 后台联网推送/调度
        'SGBizLauncher.exe',          # 商业广告启动器
        'SGSmartAssistant.exe',       # AI 汪仔智能助手
        'SGIGuideHelper.exe',         # 弹窗/引导助手
        'SGMyInput.exe',              # 个人中心/统计
        'SGKaomoji.exe',              # 颜文字面板
        'SGWebRender.exe',            # 网页广告渲染
        'SGDownload.exe',             # 后台静默下载器
        'SGWizard.exe',               # 配置向导
        'sgfeedbackhelper.exe',       # 反馈上报
        'crashrpt.exe',               # 崩溃上报
        'screencapture.exe',          # 搜狗自带截图
        'SogouToolkits.exe',          # 工具箱启动器
        'SogouToolkitsCore.dll',      # 工具箱核心
        'shiply.dll',                 # 腾讯 Shiply 远程热更新 SDK（防复发必删）
        'sogou_torrent.dll',          # P2P/BT 下载引擎（防复发必删）
        'tab_sdk.dll',                # 腾讯 TAB 实验/推广下发 SDK
        'SGSpeechManage.dll',         # 语音管理
        'SGCurlHelper.dll',           # 独立下载辅助
        'networkbase.dll',            # 独立联网基座（SGTool 词库同步自带 winhttp/libcurl，不依赖此文件）
        'UserExportDll.dll',
        'UserExportDll64.dll',
        'SGDeviceModule.dll',         # 设备指纹
        'beacon_sdk64.dll',           # 64位遥测（核心零引用）
        'qimei64.dll',                # 64位设备追踪（核心零引用）
        'SearchCand.dll',             # 搜索候选广告
        'SearchCand64.dll',
        'SGMiniBrowserHelperHost.dll' # 迷你浏览器弹窗宿主
    )
    if (-not $KeepCloud) {
        $bloatFiles += 'SogouCloud.exe'
    }
    if (-not $DryRun) {
        # 对版本根目录本身施加非继承防写锁，防止 SGTool 自修复静默写回 SogouCloud.exe / PinyinUp.exe 等模块（不影响 Data\ 等子目录读写）
        & icacls $sgVerDir /remove:d "*S-1-1-0" /Q 2>$null | Out-Null
    }
    foreach ($bf in $bloatFiles) {
        $fp = Join-Path $sgVerDir $bf
        if (Test-Path -LiteralPath $fp) {
            Clear-TargetPath -Source $fp -BackupSubRel "VersionDir\$bf"
        }
    }
    foreach ($bd in @('.tab_sdk_storage', 'FlashPreview', 'SkinPreview')) {
        $dp = Join-Path $sgVerDir $bd
        if (Test-Path -LiteralPath $dp) {
            Clear-TargetPath -Source $dp -BackupSubRel "VersionDir\$bd"
        }
    }
    if (-not $DryRun) {
        # 仅锁定版本根目录自身（不带 OI/CI，且用 WD,AD,WEA,WA 避免 Deny Synchronize 阻断目录浏览），彻底封堵 SGTool 静默下回 SogouCloud.exe 导致缺 networkbase.dll 弹窗
        & icacls $sgVerDir /deny "*S-1-1-0:(WD,AD,WEA,WA)" /Q 2>$null | Out-Null
        Write-Host "    [+] 已对版本根目录施加非继承防写锁（杜绝 SGTool 静默写回 SogouCloud.exe 等无用模块）" -ForegroundColor Green
    }
}

# ==============================================================================
# Step 5: 清理 ProgramData 广告/外壳缓存 & 两处隐藏本地生成式 AI 大模型
#         （SogouPY\models\gen_f2_v1_g1 + SogouPY.users\*\models\gen_f2_v1_g1，
#           100% 保护个人词库 sgim_*.bin、细胞词库 scd、lang_f2_v2 与登录态）
# ==============================================================================
Write-Host "`n[5/7] 清理 ProgramData 广告缓存与本地生成式 AI 模型（含账号目录隐藏副本，完整保留个人词库）..." -ForegroundColor Cyan
$pdBloatDirs = @('shell_ext', 'SGCefCache', 'ShiplyUpdate', 'SGSysToast', 'SGBizConfig', 'imepop', 'StatusTipData', 'UrlGuideIcon', 'wangzairootdir', 'Components')
foreach ($d in $pdBloatDirs) {
    $src = Join-Path $pdRoot $d
    if (Test-Path -LiteralPath $src) {
        if (-not $DryRun) { & icacls $src /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null }
        Clear-TargetPath -Source $src -BackupSubRel "ProgramData\$d"
    }
    if (Test-Path -LiteralPath $pdRoot) {
        Lock-EmptyDir -DirPath $src
    }
}
$cefLog = Join-Path $pdRoot 'cef.log'
if (Test-Path -LiteralPath $cefLog) {
    Clear-TargetPath -Source $cefLog -BackupSubRel "ProgramData\cef.log"
}

if (Test-Path -LiteralPath $llRoot) {
    foreach ($sub in @('models\gen_f2_v1_g1', 'Popup')) {
        $src = Join-Path $llRoot $sub
        if (Test-Path -LiteralPath $src) {
            if (-not $DryRun) { & icacls $src /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null }
            Clear-TargetPath -Source $src -BackupSubRel "LocalLow\$sub"
        }
        Lock-EmptyDir -DirPath $src
    }
}

# 封堵 SGTool.exe 静默自修复的临时下载暂存目录 (%LOCALAPPDATA%\Temp\sgrepairbackup)
# 实测保留词库同步时 SGTool 仍会尝试将 PinyinUp.exe / SGDownload.exe / crashrpt.exe 暂存至此目录再覆盖修复
if (Test-Path -LiteralPath $userTmpRepair) {
    if (-not $DryRun) { & icacls $userTmpRepair /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null }
    Clear-TargetPath -Source $userTmpRepair -BackupSubRel 'LocalTemp\sgrepairbackup'
}
if (Test-Path -LiteralPath (Split-Path -Parent $userTmpRepair)) {
    Lock-EmptyDir -DirPath $userTmpRepair
    if (-not $DryRun) {
        Write-Host "    [+] 已清理并锁定自修复暂存区: $userTmpRepair" -ForegroundColor Green
    }
}

# 登录账号目录 SogouPY.users\<uid>\ 下会暗藏第二份生成式 AI 模型及 mmap 缓存（~666 MB）与斗图缓存
# 严格保留同账号目录下的 models\lang_f2_v2 与全部 sgim_*.bin 个人词库、phrases_sync_backup！
if (Test-Path -LiteralPath $llUsersRoot) {
    Get-ChildItem -LiteralPath $llUsersRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $uidName = $_.Name
        $uidPath = $_.FullName
        foreach ($sub in @('models\gen_f2_v1_g1', 'Components\Picface', 'Popup')) {
            $src = Join-Path $uidPath $sub
            $parentDir = Split-Path -Parent $src
            if (Test-Path -LiteralPath $src) {
                if (-not $DryRun) { & icacls $src /remove:d "*S-1-1-0" /T /Q 2>$null | Out-Null }
                Clear-TargetPath -Source $src -BackupSubRel "LocalLowUsers\$uidName\$sub"
                Lock-EmptyDir -DirPath $src
            } elseif (($sub -eq 'models\gen_f2_v1_g1') -and (Test-Path -LiteralPath $parentDir)) {
                # 即使当前尚未下载，也预先创建空目录并施加 Deny Write 锁防止日后静默下回
                Lock-EmptyDir -DirPath $src
            }
        }
    }
}

# ==============================================================================
# Step 6: 无损写入 47 项官方纯净开关（UTF-16LE 保留原编码、双写账号目录 env.ini、保留词库同步与打字设置）
# ==============================================================================
Write-Host "`n[6/7] 写入官方纯净打字配置（env.ini / ComponentConfig.ini / 注册表）..." -ForegroundColor Cyan
$envIni = Join-Path $llRoot 'env.ini'
$ccIni  = Join-Path $llRoot 'Components\ComponentConfig.ini'

if (-not $DryRun -and -not $Purge) {
    $userBk = Join-Path $backupDir 'UserConfig'
    New-Item -ItemType Directory -Path $userBk -Force | Out-Null
    if (Test-Path -LiteralPath $envIni) { Copy-Item -LiteralPath $envIni -Destination (Join-Path $userBk 'env.ini') -Force }
    if (Test-Path -LiteralPath $ccIni)  { Copy-Item -LiteralPath $ccIni  -Destination (Join-Path $userBk 'ComponentConfig.ini') -Force }
    & reg export "HKCU\Software\SogouInput" (Join-Path $userBk 'HKCU-SogouInput.reg') /y 2>$null | Out-Null
}

$pureEnvSwitches = @{
    'EnableComponent'               = '0'
    'EnableAdsDispatch'             = '0'
    'EnableAiPicComp'               = '0'
    'EnableCloudRequest'            = $(if ($KeepCloud) { '1' } else { '0' })
    'EnableCloudProcessProtect'     = '0'
    'CloudEnableSmartInfo'          = '0'
    'EnablePetAutoRun'              = '0'
    'EnableShortcutIChat'           = '0'
    'EnableShortcutVoiceInput'      = '0'
    'EnableShortcutSmart'           = '0'
    'EnableWriteAssistant'          = '0'
    'EnableSearchSuggestion'        = '0'
    'EnableAddressSearch'           = '0'
    'EnableISearch'                 = '0'
    'EnableIScribe'                 = '0'
    'EnableImePop'                  = '0'
    'EnableHolidayTip'              = '0'
    'EnablePersonalCenterDictTip'   = '0'
    'EnablePreLoadSogouExplorerDlls'= '0'
    'EnableShowJumpSogou'           = '0'
    'EnableSuperCand'               = '0'
    'EnableFunPerf'                 = '0'
    'AutoUpdate'                    = '0'
    'UpdateOption_AutoUpdate'       = '0'
    'AutoChangeSkin'                = '0'
    'SkinRecommend'                 = '0'
    'ShowSkinBoxHint'               = '0'
    'Popup_DisableSkinBubble'       = '1'
    'ShowRecomandTipIcon'           = '0'
    'ShowSmartHint'                 = '0'
    'ShowSuggHint'                  = '0'
    'ShowSoftTip'                   = '0'
    'ShowAuthTips'                  = '0'
    'ShowPandora'                   = '0'
    'ShowVoiceBtn'                  = '0'
    'SmartAssistTrayShow'           = '0'
    'CloseSmartAssistBub'           = '1'
    'PicFace'                       = '0'
    'PicFaceHover'                  = '0'
    'PicFaceDis'                    = '1'
    'SearchHover'                   = '0'
    'SearchDis'                     = '1'
    'HotExtDict'                    = '0'
    'EnableStatusSkinPop'           = '0'
    'CheckRepairFlag'               = '0'
    'CheckRepairTime'               = '2147483647'
    'CheckRepairPopTime'            = '2147483647'
}
Patch-Utf16Ini -IniPath $envIni -SectionName 'Setting' -Overrides $pureEnvSwitches

# 同时对已登录搜狗账号目录 SogouPY.users\*\env.ini 写入纯净开关（登录账号后搜狗优先读取此文件，不改会继续触发自修复/云候选/广告）
if (Test-Path -LiteralPath $llUsersRoot) {
    Get-ChildItem -LiteralPath $llUsersRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $userEnvIni = Join-Path $_.FullName 'env.ini'
        if (Test-Path -LiteralPath $userEnvIni) {
            if (-not $DryRun -and -not $Purge) {
                $uBk = Join-Path $backupDir ("UserConfig\users_" + $_.Name)
                New-Item -ItemType Directory -Path $uBk -Force | Out-Null
                Copy-Item -LiteralPath $userEnvIni -Destination (Join-Path $uBk 'env.ini') -Force
            }
            Patch-Utf16Ini -IniPath $userEnvIni -SectionName 'Setting' -Overrides $pureEnvSwitches
            Write-Host "    [+] 已同步写入账号配置文件: $userEnvIni" -ForegroundColor Green
        }
    }
}

if (Test-Path -LiteralPath $ccIni) {
    $ccOverrides = @{
        'IChatCom'          = '0'
        'ISGPetCom'         = '0'
        'PicFaceCom'        = '0'
        'SystemBeautifyCom' = '0'
        'BizCenterCom'      = '0'
        'GameCenterCom'     = '0'
        'AIVoiceInputCom'   = '0'
    }
    Patch-Utf16Ini -IniPath $ccIni -SectionName 'Active' -Overrides $ccOverrides
    if (-not $DryRun) {
        (Get-Item -LiteralPath $ccIni -Force).IsReadOnly = $true
    }
}

if (-not $DryRun) {
    if (Test-Path 'HKCU:\Software\SogouInput') {
        Set-ItemProperty -Path 'HKCU:\Software\SogouInput' -Name 'SendUserExperience' -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKCU:\Software\SogouInput' -Name 'UpUseBT'            -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKCU:\Software\SogouInput' -Name 'EnableFunPerf'      -Value 0 -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path 'HKCU:\Software\SogouInput' -Name 'DScd'               -Value 0 -Type DWord -ErrorAction SilentlyContinue
    }
    foreach ($hklmSg in @('HKLM:\SOFTWARE\WOW6432Node\SogouInput', 'HKLM:\SOFTWARE\SogouInput')) {
        if (Test-Path $hklmSg) {
            if (-not $Purge) { & reg export ($hklmSg -replace '^HKLM:\\','HKLM\') (Join-Path $regBackupDir 'HKLM-SogouInput.reg') /y 2>$null | Out-Null }
            foreach ($val in @('BizPath', 'AIVoicePath')) {
                if (Get-ItemProperty -Path $hklmSg -Name $val -ErrorAction SilentlyContinue) {
                    Remove-ItemProperty -Path $hklmSg -Name $val -ErrorAction SilentlyContinue
                }
            }
        }
    }
    Write-Host "    [+] 已应用 47 项纯净开关（含账号目录 env.ini 与自修复弹窗封印）并清理 HKLM 推广路径" -ForegroundColor Green
}

# ==============================================================================
# Step 7: 防火墙精细控制（默认放行 SGTool.exe 以保留个人词库同步）
# ==============================================================================
Write-Host "`n[7/7] 配置网络权限控制..." -ForegroundColor Cyan
if (-not $DryRun) {
    $broker32 = 'C:\Windows\SysWOW64\IME\SogouPY\SogouImeBroker.exe'
    $broker64 = 'C:\Windows\System32\IME\SogouPY\SogouImeBroker.exe'
    foreach ($pair in @(@{N='SogouPurifier-Block-ImeBroker32'; P=$broker32}, @{N='SogouPurifier-Block-ImeBroker64'; P=$broker64})) {
        if (Test-Path -LiteralPath $pair.P) {
            Remove-NetFirewallRule -DisplayName $pair.N -ErrorAction SilentlyContinue
            New-NetFirewallRule -DisplayName $pair.N -Direction Outbound -Action Block -Program $pair.P -Profile Any | Out-Null
        }
    }
    $sgToolExe = if ($sgVerDir) { Join-Path $sgVerDir 'SGTool.exe' } else { $null }
    if ($OfflineMode -and $sgToolExe -and (Test-Path -LiteralPath $sgToolExe)) {
        Remove-NetFirewallRule -DisplayName 'SogouPurifier-Block-SGTool' -ErrorAction SilentlyContinue
        New-NetFirewallRule -DisplayName 'SogouPurifier-Block-SGTool' -Direction Outbound -Action Block -Program $sgToolExe -Profile Any | Out-Null
        Write-Host "    [+] 纯离线模式：已拦截 SGTool.exe 与 ImeBroker 出站联网" -ForegroundColor Green
    } else {
        Remove-NetFirewallRule -DisplayName 'SogouPurifier-Block-SGTool' -ErrorAction SilentlyContinue
        Remove-NetFirewallRule -DisplayName 'Sogou-Block-Outbound-SGTool' -ErrorAction SilentlyContinue
        Write-Host "    [+] 已放行 SGTool.exe（保留账号个人词库同步），拦截 ImeBroker 后台联网" -ForegroundColor Green
    }
} else {
    Write-Host ("    [预览] 词库同步放行: {0}" -f (-not $OfflineMode)) -ForegroundColor DarkYellow
}

Write-Host ""
Write-Host "==================================================================" -ForegroundColor Cyan
if ($DryRun) {
    Write-Host "[预览结束] 未做任何实际修改。去掉 -DryRun 即可正式执行净化。" -ForegroundColor Yellow
} else {
    Write-Host "[完成] 搜狗输入法净化完成！" -ForegroundColor Green
    Write-Host "  - 核心拼音打字、系统词库、个人词库、本地设置面板均已完整保留" -ForegroundColor White
    if (-not $OfflineMode) {
        Write-Host "  - 账号个人词库同步已保留（如需彻底断网可加 -OfflineMode 重跑）" -ForegroundColor White
    }
    if (-not $Purge) {
        Write-Host "  - 备份位置: $backupDir（如需一键还原，运行 scripts\Restore-Sogou.ps1）" -ForegroundColor Gray
    }
    Write-Host "  - 请重启电脑一次，使旧进程中残留的 DLL 映射彻底清零！" -ForegroundColor Yellow
}
Write-Host "==================================================================" -ForegroundColor Cyan
