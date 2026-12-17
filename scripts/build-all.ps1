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
& (Join-Path $Root 'client\scripts\build-client.ps1')
$exe = Join-Path $Root 'client\build\client\bin\tychat.exe'
if (-not (Test-Path $exe)) { throw '客户端编译失败' }

# ---------------------------------------------------------------------------
if (-not $SkipTests) {
    Step '2/6 编译并运行测试'
    & (Join-Path $Root 'client\scripts\build-client.ps1') -Test

    $oldPath = $env:PATH
    $oldPlugins = $env:QT_PLUGIN_PATH
    $oldPlatform = $env:QT_QPA_PLATFORM
    $oldFonts = $env:QT_QPA_FONTDIR
    try {
        $env:PATH = (Join-Path $QtDir 'bin') + ';' + (Join-Path $MingwDir 'bin') + ';' + $env:PATH
        $env:QT_PLUGIN_PATH = Join-Path $QtDir 'plugins'
        $env:QT_QPA_PLATFORM = 'offscreen'
        $env:QT_QPA_FONTDIR = 'C:/Windows/Fonts'

        & (Join-Path $Root 'client\build\client\bin\tychat-tests.exe')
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
& (Join-Path $Root 'client\scripts\build-client.ps1') -Tool
& (Join-Path $Root 'client\scripts\build-client.ps1') -Tool -ToolName filetest
& (Join-Path $Root 'client\scripts\build-client.ps1') -Backend

# ---------------------------------------------------------------------------
Step '3.4/6 编译独立卸载器'
& (Join-Path $Scripts 'build-installer.ps1') -Uninstaller `
    -OutFile (Join-Path $Root 'client\build\client\bin\Uninstall.exe')

Step '3.5/6 签名可执行文件'
& (Join-Path $Scripts 'sign.ps1') -Dirs (Join-Path $Root 'client\build\client\bin')

Step '4/6 打包客户端与 Hub 插件'
& (Join-Path $Scripts 'package.ps1') -SkipBuild -QtDir $QtDir
& (Join-Path $Scripts 'package.ps1') -HubPlugin

# ---------------------------------------------------------------------------
if (-not $NoInstaller) {
    Step '5/6 打包安装器'

    # 用 C# 自写安装器：不写 %TEMP%，不依赖 NSIS/Inno 运行时
    & (Join-Path $Scripts 'build-installer.ps1') `
        -DistDir (Join-Path $Root 'dist\TYChat') `
        -OutFile (Join-Path $Root 'dist\TYChat-Setup-0.1.0.exe')
    if ($LASTEXITCODE -ne 0) { throw '安装器编译失败' }

    Step '5.5/6 签名安装包'
    & (Join-Path $Scripts 'sign.ps1') -Files (Join-Path $Root 'dist\TYChat-Setup-0.1.0.exe')

    Step '5.6/6 打包 Hub 插件安装器'
    & (Join-Path $Scripts 'build-installer.ps1') -Hub
    if ($LASTEXITCODE -ne 0) { throw 'Hub 插件安装器编译失败' }
    & (Join-Path $Scripts 'sign.ps1') -Files (Join-Path $Root 'dist\TYChat-Hub-Setup.exe')

    Step '5.7/6 打包官方插件安装管理器'
    & (Join-Path $Scripts 'build-installer.ps1') -OfficialPlugins
    if ($LASTEXITCODE -ne 0) { throw '官方插件安装管理器编译失败' }
    & (Join-Path $Scripts 'sign.ps1') -Files (Join-Path $Root 'dist\TYChat-OfficialPlugins-Setup.exe')

    Write-Host ''
    foreach ($name in @('TYChat-Setup-0.1.0.exe', 'TYChat-Hub-Setup.exe', 'TYChat-OfficialPlugins-Setup.exe')) {
        $f = Join-Path $Root ('dist\' + $name)
        if (Test-Path $f) {
            Write-Host ("安装包: {0}  ({1:N1} MB)" -f $f, ((Get-Item $f).Length / 1MB)) -ForegroundColor Green
        }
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
Write-Host '  client/build/client/bin/tychat.exe        客户端'
Write-Host '  client/build/client/bin/tychat-tests.exe  测试'
Write-Host '  client/build/client/bin/tychat-probe.exe  探测工具'
Write-Host '  client/build/client/bin/tychat-filetest.exe 文件传输验证工具'
Write-Host '  client/build/client/bin/TYChat-backend.exe 服务端启动器'
Write-Host '  dist/TYChat/                       客户端便携目录（含 ExPlugin）'
Write-Host '  dist/TYChat-Hub-Plugin/            Hub 插件目录'
if (-not $NoInstaller) {
    Write-Host '  dist/TYChat-Setup-0.1.0.exe        客户端安装包'
    Write-Host '  dist/TYChat-Hub-Setup.exe          Hub 插件安装程序'
    Write-Host '  dist/TYChat-OfficialPlugins-Setup.exe 官方插件安装管理器'
}
