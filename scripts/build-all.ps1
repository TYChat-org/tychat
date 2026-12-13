#requires -Version 7.0
<#
.SYNOPSIS
    TYChat 一键构建：客户端 → 测试 → 探测工具 → 便携目录 → 安装包。

.EXAMPLE
    pwsh -NoProfile -File scripts\build-all.ps1
    pwsh -NoProfile -File scripts\build-all.ps1 -SkipTests
#>
param(
    [switch]$SkipTests,
    [switch]$NoInstaller,
    [string]$QtDir    = 'D:\Qt\6.8.3\mingw_64',
    [string]$MingwDir = 'D:\Qt\Tools\mingw1310_64'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Root    = Split-Path -Parent $PSScriptRoot
$Scripts = $PSScriptRoot
$started = Get-Date

function Step([string]$text) {
    Write-Host ''
    Write-Host ('─' * 60) -ForegroundColor DarkGray
    Write-Host "  $text" -ForegroundColor Cyan
    Write-Host ('─' * 60) -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
Step '1/6 编译客户端'
& (Join-Path $Scripts 'build-client.ps1')
$exe = Join-Path $Root 'build\client\bin\tychat.exe'
if (-not (Test-Path $exe)) { throw '客户端编译失败' }

# ---------------------------------------------------------------------------
if (-not $SkipTests) {
    Step '2/6 编译并运行测试'
    & (Join-Path $Scripts 'build-client.ps1') -Test

    $oldPath = $env:PATH
    $oldPlugins = $env:QT_PLUGIN_PATH
    $oldPlatform = $env:QT_QPA_PLATFORM
    $oldFonts = $env:QT_QPA_FONTDIR
    try {
        $env:PATH = (Join-Path $QtDir 'bin') + ';' + (Join-Path $MingwDir 'bin') + ';' + $env:PATH
        $env:QT_PLUGIN_PATH = Join-Path $QtDir 'plugins'
        $env:QT_QPA_PLATFORM = 'offscreen'
        $env:QT_QPA_FONTDIR = 'C:/Windows/Fonts'

        & (Join-Path $Root 'build\client\bin\tychat-tests.exe')
        if ($LASTEXITCODE -ne 0) { throw "测试失败（退出码 $LASTEXITCODE）" }
    } finally {
        $env:PATH = $oldPath
        $env:QT_PLUGIN_PATH = $oldPlugins
        $env:QT_QPA_PLATFORM = $oldPlatform
        $env:QT_QPA_FONTDIR = $oldFonts
    }
} else {
    Write-Host '  （跳过测试）' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
Step '3/6 编译工具'
& (Join-Path $Scripts 'build-client.ps1') -Tool
& (Join-Path $Scripts 'build-client.ps1') -Backend

# ---------------------------------------------------------------------------
Step '4/6 打包便携目录'
& (Join-Path $Scripts 'package.ps1') -SkipBuild -QtDir $QtDir

# ---------------------------------------------------------------------------
if (-not $NoInstaller) {
    Step '5/6 打包安装器'

    $makensis = 'C:\Program Files (x86)\NSIS\makensis.exe'
    if (-not (Test-Path $makensis)) { throw "缺少 NSIS: $makensis" }

    & $makensis /V2 (Join-Path $Root 'installer\tychat.nsi')
    if ($LASTEXITCODE -ne 0) { throw 'NSIS 编译失败' }

    $setup = Join-Path $Root 'dist\TYChat-Setup-0.1.0.exe'
    if (Test-Path $setup) {
        Write-Host ''
        Write-Host ("安装包: {0}  ({1:N1} MB)" -f $setup, ((Get-Item $setup).Length / 1MB)) -ForegroundColor Green
    }
} else {
    Write-Host '  （跳过安装器）' -ForegroundColor DarkGray
}

# ---------------------------------------------------------------------------
$elapsed = (Get-Date) - $started
Write-Host ''
Write-Host ('═' * 60) -ForegroundColor Green
Write-Host '  构建完成' -ForegroundColor Green
Write-Host ('═' * 60) -ForegroundColor Green
Write-Host ("  耗时: {0:mm\:ss}" -f $elapsed)
Write-Host ''
Write-Host '产物:'
Write-Host '  build/client/bin/tychat.exe        客户端'
Write-Host '  build/client/bin/tychat-tests.exe  测试'
Write-Host '  build/client/bin/tychat-probe.exe  探测工具'
Write-Host '  build/client/bin/TYChat-backend.exe 服务端启动器'
Write-Host '  dist/TYChat/                       便携目录'
if (-not $NoInstaller) {
    Write-Host '  dist/TYChat-Setup-0.1.0.exe        安装包'
}
