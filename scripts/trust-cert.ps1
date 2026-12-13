#requires -Version 5.1
<#
.SYNOPSIS
    把 TYChat 的代码签名证书导入系统信任链（需要管理员权限）。

.DESCRIPTION
    做完这一步之后：
      - 文件属性 → 数字签名 的状态会从「未知错误」变成「有效」
      - 双击安装器不再提示「未知发布者」
      - SmartScreen 的拦截也会大幅减少（仍可能因为下载来源提示）

    做的事情：
      1. 从当前用户的个人证书库导出签名证书（不含私钥）
      2. 导入到「本地计算机 → 受信任的根证书颁发机构」
      3. 导入到「本地计算机 → 受信任的发布者」

    影响范围：全机（所有用户）。如需撤销，可在 certlm.msc 里删除该证书。

.EXAMPLE
    右键「以管理员身份运行 PowerShell」：
      pwsh -NoProfile -File scripts\trust-cert.ps1
#>
param(
    [string]$Subject = 'CN=neolxsky'
)

$ErrorActionPreference = 'Stop'

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-Admin)) {
    Write-Host '需要管理员权限。' -ForegroundColor Red
    Write-Host ''
    Write-Host '请以管理员身份打开 PowerShell，然后执行：'
    Write-Host ('  pwsh -NoProfile -File "' + $PSCommandPath + '"')
    Read-Host '按回车退出'
    exit 1
}

Write-Host ''
Write-Host '========================================================' -ForegroundColor Cyan
Write-Host '  导入 TYChat 代码签名证书到受信任根' -ForegroundColor Cyan
Write-Host '========================================================' -ForegroundColor Cyan

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[1/3] 查找证书 ...' -ForegroundColor Cyan

$cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -ErrorAction SilentlyContinue |
        Where-Object { $_.Subject -eq $Subject } |
        Sort-Object NotAfter -Descending |
        Select-Object -First 1

if (-not $cert) {
    Write-Host ('      找不到 ' + $Subject + ' 的代码签名证书。') -ForegroundColor Red
    Write-Host '      请先运行 scripts\sign.ps1 生成并签名。'
    Read-Host '按回车退出'
    exit 1
}

Write-Host ('      Subject : ' + $cert.Subject)
Write-Host ('      Thumbprint: ' + $cert.Thumbprint)
Write-Host ('      有效期至: ' + $cert.NotAfter)

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[2/3] 导入到系统信任存储 ...' -ForegroundColor Cyan

$tmpDir = Join-Path $PSScriptRoot '..\build\tmp'
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
$cerPath = Join-Path $tmpDir 'tychat-codesign.cer'

Export-Certificate -Cert $cert -FilePath $cerPath -Force | Out-Null
Write-Host ('      已导出: ' + $cerPath)

foreach ($store in @('Root', 'TrustedPublisher')) {
    $loc = 'Cert:\LocalMachine\' + $store
    try {
        Import-Certificate -FilePath $cerPath -CertStoreLocation $loc -ErrorAction Stop | Out-Null
        Write-Host ('      已导入: ' + $store) -ForegroundColor Green
    } catch {
        Write-Host ('      导入 ' + $store + ' 失败: ' + $_.Exception.Message) -ForegroundColor Red
    }
}

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[3/3] 验证签名状态 ...' -ForegroundColor Cyan

$samples = @(
    'dist\TYChat-Setup-0.1.0.exe'
    'dist\TYChat-Client-Setup-0.1.0.exe'
    'dist\TYChat\tychat.exe'
)

foreach ($rel in $samples) {
    $p = Join-Path (Split-Path $PSScriptRoot -Parent) $rel
    if (-not (Test-Path $p)) { continue }

    $sig = Get-AuthenticodeSignature $p
    $color = if ($sig.Status -eq 'Valid') { 'Green' } else { 'Yellow' }
    Write-Host ('  ' + (Split-Path $p -Leaf).PadRight(32) + ' ' + $sig.Status) -ForegroundColor $color
}

Write-Host ''
Write-Host '完成。如果状态仍不是 Valid，请注销或重启后重试。' -ForegroundColor Cyan
Write-Host ''
Read-Host '按回车退出'
