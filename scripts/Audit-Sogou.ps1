<#
.SYNOPSIS
    Audit-Sogou - 搜狗输入法净化前后体检工具（纯只读，无需管理员权限）
.DESCRIPTION
    扫描本机搜狗输入法的垃圾组件体积、驻留进程内存、向 Chrome/Explorer 等软件注入的 DLL、
    Explorer 右键广告扩展、SogouSvc 服务状态、目录防写锁以及词库同步放行状态。
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'SilentlyContinue'

$sgRoot = $null; $sgVer = $null
foreach ($rp in @('HKLM:\SOFTWARE\WOW6432Node\SogouInput', 'HKLM:\SOFTWARE\SogouInput')) {
    if (Test-Path $rp) {
        $p = Get-ItemProperty -Path $rp
        if ($p.'(default)') { $sgRoot = $p.'(default)' }
        if ($p.Version)     { $sgVer  = $p.Version }
        if ($sgRoot) { break }
    }
}
if (-not $sgRoot) { $sgRoot = 'C:\Program Files (x86)\SogouInput' }
$sgVerDir = if ($sgVer -and (Test-Path (Join-Path $sgRoot $sgVer))) { Join-Path $sgRoot $sgVer } else {
    (Get-ChildItem -LiteralPath $sgRoot -Directory | Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } | Sort-Object Name -Descending | Select-Object -First 1).FullName
}
$sgComp = Join-Path $sgRoot 'Components'
$pdRoot = Join-Path $env:ProgramData 'SogouInput'
$llRoot      = Join-Path $env:USERPROFILE 'AppData\LocalLow\SogouPY'
$llUsersRoot = Join-Path $env:USERPROFILE 'AppData\LocalLow\SogouPY.users'
$userTmpRepair = Join-Path $env:USERPROFILE 'AppData\Local\Temp\sgrepairbackup'

function Measure-DirMB {
    param([string]$P)
    if (-not (Test-Path -LiteralPath $P)) { return 0 }
    $s = (Get-ChildItem -LiteralPath $P -Recurse -File -Force | Measure-Object Length -Sum).Sum
    if (-not $s) { return 0 }
    return [math]::Round($s / 1MB, 2)
}

Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host " SogouPurifier 体检报告 (只读诊断)" -ForegroundColor White
Write-Host "==================================================================" -ForegroundColor Cyan
Write-Host "  安装目录 : $sgRoot"
Write-Host "  版本目录 : $sgVerDir"

Write-Host "`n[1] Components 垃圾组件占用:" -ForegroundColor Cyan
$bloatComps = @('ai_voice_input','SGRender','biz_center','IChat','isgpet','HandInput','game_center','systembeautify','PicFace','SogouFlash','biz_pdf','AppBox')
$compTotal = 0
foreach ($c in $bloatComps) {
    $cp = Join-Path $sgComp $c
    $mb = Measure-DirMB -P $cp
    $compTotal += $mb
    $locked = $false
    if (Test-Path -LiteralPath $cp) {
        $acl = (Get-Acl -LiteralPath $cp).Access | Where-Object { $_.AccessControlType -eq 'Deny' -and $_.FileSystemRights -match 'Write' }
        $locked = [bool]$acl
    }
    $tag = if ($mb -eq 0 -and $locked) { '纯净+已锁' } elseif ($mb -eq 0) { '已清空' } else { '存在残留' }
    Write-Host ("  {0,-18} | {1,7:N2} MB | {2}" -f $c, $mb, $tag)
}
Write-Host ("  合计垃圾组件: {0:N2} MB" -f $compTotal) -ForegroundColor $(if ($compTotal -eq 0) { 'Green' } else { 'Yellow' })

Write-Host "`n[2] ProgramData 广告缓存 & 本地生成式 AI 大模型:" -ForegroundColor Cyan
$aiMB = Measure-DirMB -P (Join-Path $llRoot 'models\gen_f2_v1_g1')
$seMB = Measure-DirMB -P (Join-Path $pdRoot 'shell_ext')
$cfMB = Measure-DirMB -P (Join-Path $pdRoot 'SGCefCache')
Write-Host ("  SogouPY\gen_f2_v1_g1   : {0,7:N2} MB" -f $aiMB)
if (Test-Path -LiteralPath $llUsersRoot) {
    $uAiMB = 0
    $uPicMB = 0
    Get-ChildItem -LiteralPath $llUsersRoot -Directory | ForEach-Object {
        $uAiMB  += Measure-DirMB -P (Join-Path $_.FullName 'models\gen_f2_v1_g1')
        $uPicMB += Measure-DirMB -P (Join-Path $_.FullName 'Components\Picface')
    }
    Write-Host ("  SogouPY.users AI 模型#2: {0,7:N2} MB" -f $uAiMB)
    Write-Host ("  SogouPY.users Picface  : {0,7:N2} MB" -f $uPicMB)
}
Write-Host ("  ProgramData\shell_ext  : {0,7:N2} MB" -f $seMB)
Write-Host ("  ProgramData\SGCefCache : {0,7:N2} MB" -f $cfMB)

Write-Host "`n[3] 正在运行的搜狗进程与内存:" -ForegroundColor Cyan
$sgProcs = Get-Process | Where-Object { $_.ProcessName -match 'sogou|sgtool|pinyin|biz_helper' }
if ($sgProcs) {
    $sgProcs | ForEach-Object {
        Write-Host ("  PID={0,-6} | {1,-18} | {2,7:N1} MB" -f $_.Id, $_.ProcessName, ($_.WorkingSet64 / 1MB))
    }
} else {
    Write-Host "  无常驻后台进程" -ForegroundColor Green
}

Write-Host "`n[4] 搜狗垃圾 DLL 注入检测 (Chrome / Explorer / QQ 等):" -ForegroundColor Cyan
$injectedCount = 0
Get-Process | Where-Object { $_.ProcessName -match '^(chrome|msedge|explorer|QQ|WeChat|cloudmusic|Code|ChatGPT|Antigravity)$' } | ForEach-Object {
    $mods = $_.Modules | Where-Object { $_.FileName -match 'SogouInput\\Components|biz_shellext' }
    if ($mods) {
        $injectedCount++
        $names = ($mods.ModuleName | Sort-Object -Unique) -join ', '
        Write-Host ("  [!] {0} (PID {1}): {2}" -f $_.ProcessName, $_.Id, $names) -ForegroundColor Yellow
    }
}
if ($injectedCount -eq 0) {
    Write-Host "  [OK] 未检测到任何搜狗垃圾组件 DLL 注入（0 注入）！" -ForegroundColor Green
}

Write-Host "`n[5] 服务 / 右键扩展 / 词库同步状态:" -ForegroundColor Cyan
$svc = Get-Service -Name 'SogouSvc'
Write-Host ("  SogouSvc 服务         : {0}" -f $(if ($svc) { "$($svc.Status) ($($svc.StartType))" } else { '已永久删除' }))
$ctxHit = $false
foreach ($k in @(
    'Registry::HKLM\SOFTWARE\Classes\*\shellex\ContextMenuHandlers\    sgshellext',
    'Registry::HKLM\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers\    sgshellext',
    'Registry::HKLM\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers\    sgshellext2'
)) {
    if (Test-Path -LiteralPath $k) { $ctxHit = $true }
}
Write-Host ("  Explorer 右键广告扩展 : {0}" -f $(if ($ctxHit) { '存在残留' } else { '已彻底清除' }))
$fwBlockTool = Get-NetFirewallRule -DisplayName 'SogouPurifier-Block-SGTool','Sogou-Block-Outbound-SGTool'
Write-Host ("  账号词库同步 (SGTool) : {0}" -f $(if ($fwBlockTool) { '已被防火墙拦截 (纯离线模式)' } else { '已放行 (可正常同步个人词库)' }))
$cloudExe = if ($sgVerDir) { Join-Path $sgVerDir 'SogouCloud.exe' } else { $null }
$verLocked = $false
if ($sgVerDir -and (Test-Path -LiteralPath $sgVerDir)) {
    $verLocked = [bool]((Get-Acl -LiteralPath $sgVerDir).Access | Where-Object { $_.AccessControlType -eq 'Deny' -and $_.FileSystemRights -match 'Write' })
}
Write-Host ("  SogouCloud / 版本目录 : {0} | 版本根目录锁: {1}" -f $(if ($cloudExe -and (Test-Path -LiteralPath $cloudExe)) { '存在 SogouCloud.exe (可能回血)' } else { '纯净无回血' }), $(if ($verLocked) { '已锁' } else { '未锁' }))
$tmpRepMB = Measure-DirMB -P $userTmpRepair
$tmpRepLocked = $false
if (Test-Path -LiteralPath $userTmpRepair) {
    $tmpRepLocked = [bool]((Get-Acl -LiteralPath $userTmpRepair).Access | Where-Object { $_.AccessControlType -eq 'Deny' -and $_.FileSystemRights -match 'Write' })
}
Write-Host ("  自修复暂存区(Temp)    : {0:N2} MB | 防写锁: {1}" -f $tmpRepMB, $(if ($tmpRepLocked) { '已封堵' } else { '未锁' }))
Write-Host "==================================================================" -ForegroundColor Cyan
