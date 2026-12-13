#requires -Version 5.1
<#
.SYNOPSIS
    修复 Windows 临时目录（%TEMP%）——需要管理员权限运行。

.DESCRIPTION
    做的事：
      1. 检查 TEMP 目录与环境变量
      2. 重置 TEMP 目录的权限继承（恢复为系统默认）
      3. 清理 7 天前的临时文件
      4. 验证可写性

    注意：本脚本会修改 ACL 与删除旧临时文件，运行前请确认。
    如果只是想让 TYChat 安装器能跑，其实不需要本脚本——
    新的 C# 安装器已经完全不依赖 %TEMP%。

.EXAMPLE
    右键「使用 PowerShell 运行」（需管理员）
    或：  pwsh -NoProfile -File scripts\fix-temp.ps1
#>
param(
    [switch]$SkipClean,
    [switch]$SkipAcl
)

$ErrorActionPreference = 'Continue'

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    Write-Host '需要管理员权限。' -ForegroundColor Red
    Write-Host '请右键此脚本 →「以管理员身份运行 PowerShell」，再执行：'
    Write-Host ('  pwsh -NoProfile -File "' + $PSCommandPath + '"')
    Read-Host '按回车退出'
    exit 1
}

$temp = [Environment]::GetEnvironmentVariable('TEMP', 'User')
if (-not $temp) { $temp = $env:TEMP }

Write-Host ''
Write-Host '========================================================' -ForegroundColor Cyan
Write-Host '  修复 Windows 临时目录' -ForegroundColor Cyan
Write-Host '========================================================' -ForegroundColor Cyan
Write-Host ("  TEMP = " + $temp)

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[1/4] 检查目录 ...' -ForegroundColor Cyan

if (-not (Test-Path $temp)) {
    Write-Host '      目录不存在，正在创建 ...'
    New-Item -ItemType Directory -Force -Path $temp | Out-Null
}

$item = Get-Item $temp -Force
Write-Host ("      属性   : " + $item.Attributes)
Write-Host ("      链接   : " + $(if ($item.LinkType) { $item.LinkType } else { '普通目录' }))

$acl = Get-Acl $temp
Write-Host ("      所有者 : " + $acl.Owner)

# ---------------------------------------------------------------------------
if (-not $SkipAcl) {
    Write-Host ''
    Write-Host '[2/4] 重置权限继承 ...' -ForegroundColor Cyan

    # /reset 恢复为从父目录继承的默认权限；/T 递归；/C 忽略错误继续
    & icacls $temp /reset /T /C 2>&1 | Select-Object -Last 3

    # 显式补一条当前用户完全控制（防止继承链异常）
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    & icacls $temp /grant ("{0}:(OI)(CI)F" -f $user) /C 2>&1 | Select-Object -Last 2

    Write-Host '      已重置'
} else {
    Write-Host ''
    Write-Host '[2/4] 跳过权限重置' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
if (-not $SkipClean) {
    Write-Host ''
    Write-Host '[3/4] 清理 7 天前的临时文件 ...' -ForegroundColor Cyan

    $cutoff = (Get-Date).AddDays(-7)
    $removed = 0
    $freed = 0

    Get-ChildItem $temp -Force -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.LastWriteTime -lt $cutoff) {
            try {
                $size = 0
                if (-not $_.PSIsContainer) { $size = $_.Length }
                Remove-Item $_.FullName -Recurse -Force -ErrorAction Stop
                $removed++
                $freed += $size
            } catch { }
        }
    }

    Write-Host ("      删除 " + $removed + " 项，释放 " + [math]::Round($freed / 1MB, 1) + " MB")
} else {
    Write-Host ''
    Write-Host '[3/4] 跳过清理' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[4/4] 验证写入 ...' -ForegroundColor Cyan

$ok = $false
try {
    $probeDir = Join-Path $temp ('tychat-probe-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $probeDir -ErrorAction Stop | Out-Null
    $probeFile = Join-Path $probeDir 'test.txt'
    Set-Content -Path $probeFile -Value 'ok' -ErrorAction Stop
    $content = Get-Content $probeFile -Raw
    Remove-Item $probeDir -Recurse -Force
    $ok = ($content.Trim() -eq 'ok')
} catch {
    Write-Host ('      失败: ' + $_.Exception.Message) -ForegroundColor Red
}

Write-Host ''
if ($ok) {
    Write-Host '  TEMP 已可正常读写 ✓' -ForegroundColor Green
    Write-Host ''
    Write-Host '  现在 NSIS / Inno 安装器也能正常运行了。'
} else {
    Write-Host '  TEMP 仍然不可写。' -ForegroundColor Red
    Write-Host ''
    Write-Host '  可能原因：'
    Write-Host '    - 第三方安全软件拦截（检查杀软/EDR 的「文件夹保护」）'
    Write-Host '    - 磁盘配额已满'
    Write-Host '    - 组策略限制（gpedit → 计算机配置 → Windows 设置 → 安全设置 → 文件系统）'
    Write-Host ''
    Write-Host '  作为替代：TYChat 的 C# 安装器不依赖 TEMP，可直接使用。'
}

Write-Host ''
Read-Host '按回车退出'
