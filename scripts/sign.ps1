#requires -Version 5.1
<#
.SYNOPSIS
    给 TYChat 的可执行文件打数字签名。

.DESCRIPTION
    使用自签名代码签名证书（Subject: CN=neolxsky）。

    自签名的含义：
      - 文件属性 → 数字签名 里能看到签名者和时间，签名本身有效
      - 但证书不在系统的「受信任的根证书颁发机构」里，
        Windows 仍会提示「未知发布者」
      - 要消除提示，需要把证书导入受信任根（管理员操作，且影响全机）

    证书保存在 Cert:\CurrentUser\My，按 Subject 查找；不存在则自动创建。

.PARAMETER Files
    要签名的文件路径列表。

.PARAMETER Subject
    证书 Subject，默认 CN=neolxsky。

.PARAMETER Timestamp
    是否加时间戳（需要能访问外网时间戳服务器，失败会降级为无时间戳）。

.EXAMPLE
    pwsh -NoProfile -File scripts\sign.ps1 -Files build\client\bin\tychat.exe
#>
param(
    [string[]]$Files = @(),

    # 扫描这些目录下所有 *.exe 一并签名
    [string[]]$Dirs = @(),

    [string]$Subject = 'CN=neolxsky',

    [switch]$Timestamp
)

$ErrorActionPreference = 'Stop'

# 合并 -Files 与 -Dirs 扫描结果
$allFiles = @()
foreach ($f in $Files) { if ($f) { $allFiles += $f } }
foreach ($d in $Dirs) {
    if (-not $d) { continue }
    if (-not (Test-Path $d)) { continue }
    Get-ChildItem -Path $d -Filter '*.exe' -File | ForEach-Object { $allFiles += $_.FullName }
}
$allFiles = $allFiles | Select-Object -Unique

if ($allFiles.Count -eq 0) {
    throw '没有要签名的文件（用 -Files 指定文件，或用 -Dirs 指定目录）。'
}
$Files = $allFiles

# ---------------------------------------------------------------------------
# 工具
# ---------------------------------------------------------------------------
$SigntoolCandidates = @(
    'C:\Program Files (x86)\Windows Kits\10\bin\10.0.26100.0\x64\signtool.exe'
    'C:\Program Files (x86)\Windows Kits\10\bin\10.0.19041.0\x64\signtool.exe'
    'C:\Program Files (x86)\Windows Kits\10\bin\x64\signtool.exe'
)

$Signtool = $null
foreach ($c in $SigntoolCandidates) {
    if (Test-Path $c) { $Signtool = $c; break }
}
if (-not $Signtool) {
    throw '找不到 signtool.exe，请确认已安装 Windows SDK。'
}

# ---------------------------------------------------------------------------
# 证书
# ---------------------------------------------------------------------------
Write-Host '[1/2] 准备代码签名证书 ...' -ForegroundColor Cyan

$cert = Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert -ErrorAction SilentlyContinue |
        Where-Object { $_.Subject -eq $Subject } |
        Sort-Object NotAfter -Descending |
        Select-Object -First 1

if ($cert) {
    Write-Host ("      复用现有证书: " + $cert.Thumbprint)
} else {
    Write-Host '      未找到，创建自签名证书 ...'
    $cert = New-SelfSignedCertificate `
        -Subject $Subject `
        -Type CodeSigningCert `
        -KeyUsage DigitalSignature `
        -FriendlyName 'TYChat 代码签名' `
        -CertStoreLocation 'Cert:\CurrentUser\My' `
        -NotAfter (Get-Date).AddYears(3) `
        -KeyExportPolicy Exportable

    Write-Host ("      已创建: " + $cert.Thumbprint)
}

Write-Host ("      签名者 : " + $cert.Subject)
Write-Host ("      有效期 : " + $cert.NotAfter)

# ---------------------------------------------------------------------------
# 签名
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '[2/2] 签名文件 ...' -ForegroundColor Cyan

$okCount = 0
$failCount = 0

foreach ($f in $Files) {
    if (-not (Test-Path $f)) {
        Write-Host ("      跳过（不存在）: " + $f) -ForegroundColor DarkGray
        continue
    }

    $name = Split-Path $f -Leaf

    $args = @(
        'sign'
        '/fd', 'SHA256'
        '/sha1', $cert.Thumbprint
        '/d', 'TYChat'
    )

    if ($Timestamp) {
        $args += @('/tr', 'http://timestamp.digicert.com', '/td', 'SHA256')
    }

    $args += $f

    & $Signtool @args 2>&1 | Out-Null
    $code = $LASTEXITCODE

    if ($code -ne 0 -and $Timestamp) {
        # 时间戳服务器不可达时降级重签
        Write-Host ("      时间戳失败，改为无时间戳重签: " + $name) -ForegroundColor DarkGray
        $args2 = @('sign', '/fd', 'SHA256', '/sha1', $cert.Thumbprint, '/d', 'TYChat', $f)
        & $Signtool @args2 2>&1 | Out-Null
        $code = $LASTEXITCODE
    }

    if ($code -eq 0) {
        $okCount++
        Write-Host ("      OK   " + $name) -ForegroundColor Green
    } else {
        $failCount++
        Write-Host ("      失败 " + $name + "（退出码 " + $code + "）") -ForegroundColor Red
    }
}

# ---------------------------------------------------------------------------
# 验证
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '验证签名：' -ForegroundColor Cyan
foreach ($f in $Files) {
    if (-not (Test-Path $f)) { continue }
    $sig = Get-AuthenticodeSignature $f
    $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '(无)' }
    Write-Host ("  " + (Split-Path $f -Leaf).PadRight(28) + " " + $sig.Status + "   签名者: " + $signer)
}

Write-Host ''
Write-Host ("完成：成功 " + $okCount + "，失败 " + $failCount) -ForegroundColor $(if ($failCount -eq 0) { 'Green' } else { 'Yellow' })
Write-Host ''
Write-Host '提示：自签名证书不在系统受信任根中，Windows 仍会显示「未知发布者」。' -ForegroundColor DarkGray
Write-Host '      如需消除提示，需以管理员身份把证书导入「受信任的根证书颁发机构」。' -ForegroundColor DarkGray

if ($failCount -gt 0) { exit 1 }
