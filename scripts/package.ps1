#requires -Version 7.0
<#
.SYNOPSIS
    把 TYChat 打包成可独立运行的便携目录。

.DESCRIPTION
    产物结构：
      dist/TYChat/
        tychat.exe            客户端
        Qt6*.dll              运行库
        platforms/ styles/ ... Qt 插件
        node/node.exe         内置 Node 运行时（Hub 用）
        server/*.js           零依赖服务端

    中文路径规避：
      windeployqt 与 moc 一样是 Qt 程序，argv 按 UTF-8 解析，中文绝对路径会出问题。
      因此先把 exe 拷到 %TEMP%\tychat-deploy（ASCII 路径）里部署，再把结果拷回 dist。

.PARAMETER QtDir
    Qt 套件目录。

.PARAMETER SkipBuild
    跳过重新编译，直接用现有 build/client/bin/tychat.exe。
#>
param(
    [string]$QtDir = 'D:\Qt\6.8.3\mingw_64',
    [switch]$SkipBuild,
    # 仅客户端（阉割版）：不打包 node / server / backend
    [switch]$ClientOnly
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Root    = Split-Path -Parent $PSScriptRoot
$ExeSrc  = Join-Path $Root 'build\client\bin\tychat.exe'
$DistDir = if ($ClientOnly) { Join-Path $Root 'dist\TYChat-Client' } else { Join-Path $Root 'dist\TYChat' }

# ---------------------------------------------------------------------------
if (-not $SkipBuild) {
    Write-Host '[1/6] 编译客户端 ...' -ForegroundColor Cyan
    & (Join-Path $PSScriptRoot 'build-client.ps1')
    if (-not (Test-Path $ExeSrc)) { throw "编译后仍找不到 $ExeSrc" }
} else {
    Write-Host '[1/6] 跳过编译' -ForegroundColor DarkGray
    if (-not (Test-Path $ExeSrc)) { throw "找不到 $ExeSrc，请先跑一次 build-client.ps1" }
}

$WindeployQt = Join-Path $QtDir 'bin\windeployqt.exe'
if (-not (Test-Path $WindeployQt)) { throw "缺少 windeployqt: $WindeployQt" }

# ---------------------------------------------------------------------------
Write-Host '[2/6] 在 ASCII 暂存目录部署 Qt 依赖 ...' -ForegroundColor Cyan
$Stage = Join-Path $env:TEMP 'tychat-deploy'
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

Copy-Item $ExeSrc (Join-Path $Stage 'tychat.exe')

$deployArgs = @(
    '--release',
    '--no-translations',           # 省掉几十种语言包
    '--no-system-d3d-compiler',
    '--no-opengl-sw',              # 软件 OpenGL 渲染器约 20 MB，用不到
    '--no-quick-import',
    '--verbose', '0',
    'tychat.exe'
)

Push-Location $Stage
try {
    & $WindeployQt @deployArgs
    if ($LASTEXITCODE -ne 0) { throw "windeployqt 失败（退出码 $LASTEXITCODE）" }
} finally {
    Pop-Location
}

# ---------------------------------------------------------------------------
Write-Host '[3/6] 拷贝到 dist ...' -ForegroundColor Cyan
if (Test-Path $DistDir) { Remove-Item -Recurse -Force $DistDir }
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

Get-ChildItem -Path $Stage | ForEach-Object {
    Copy-Item $_.FullName (Join-Path $DistDir $_.Name) -Recurse -Force
}

# 清掉运行时可能被第三方输入法（搜狗等）注入写进当前目录的日志
$junk = @('debug.log', '*.log', '*.pdb', '*.ilk', '*.exp', '*.lib')
foreach ($pattern in $junk) {
    Get-ChildItem -Path $DistDir -Filter $pattern -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
if ($ClientOnly) {
    Write-Host '[4/6] 精简版：跳过 Node 运行时与服务端' -ForegroundColor Yellow
} else {
    Write-Host '[4/6] 打包 Node 运行时与服务端 ...' -ForegroundColor Cyan
    $NodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
    if (-not $NodeExe) { throw '找不到 node.exe，请确认 Node.js 已安装' }

    $NodeDir = Join-Path $DistDir 'node'
    New-Item -ItemType Directory -Force -Path $NodeDir | Out-Null
    Copy-Item $NodeExe (Join-Path $NodeDir 'node.exe')

    $ServerSrc = Join-Path $Root 'server'
    $ServerDst = Join-Path $DistDir 'server'
    New-Item -ItemType Directory -Force -Path $ServerDst | Out-Null

    # 只带运行需要的文件，不带 test/
    Get-ChildItem -Path $ServerSrc -Filter '*.js' -File | ForEach-Object {
        Copy-Item $_.FullName (Join-Path $ServerDst $_.Name)
    }
    Copy-Item (Join-Path $Root 'package.json') (Join-Path $DistDir 'package.json')
}

# ---------------------------------------------------------------------------
# 独立卸载器（红色卸载图标），两个版本都要带
$uninstaller = Join-Path $Root 'build\client\bin\Uninstall.exe'
if (Test-Path $uninstaller) {
    Copy-Item $uninstaller (Join-Path $DistDir 'Uninstall.exe') -Force
    Write-Host '      已加入 Uninstall.exe'
} else {
    Write-Host '      [警告] 找不到 Uninstall.exe，请先跑 build-installer.ps1 -Uninstaller' -ForegroundColor Yellow
}

if ($ClientOnly) {
    Write-Host '[5/6] 精简版：跳过服务端启动器' -ForegroundColor Yellow
} else {
    Write-Host '[5/6] 拷贝服务端启动器 ...' -ForegroundColor Cyan
    $backend = Join-Path $Root 'build\client\bin\TYChat-backend.exe'
    if (-not (Test-Path $backend)) {
        throw "找不到 $backend，请先跑 build-client.ps1 -Backend"
    }
    Copy-Item $backend (Join-Path $DistDir 'TYChat-backend.exe')
    Write-Host '      TYChat-backend.exe'
}

# ---------------------------------------------------------------------------
Write-Host '[6/6] 统计 ...' -ForegroundColor Cyan
$total = (Get-ChildItem -Path $DistDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
$count = (Get-ChildItem -Path $DistDir -Recurse -File | Measure-Object).Count

Write-Host ''
Write-Host ("便携目录: {0}" -f $DistDir) -ForegroundColor Green
Write-Host ("文件数  : {0}" -f $count)
Write-Host ("总大小  : {0:N1} MB" -f ($total / 1MB))
Write-Host ''
Write-Host '顶层内容:'
Get-ChildItem -Path $DistDir | Sort-Object Name | ForEach-Object {
    $tag = if ($_.PSIsContainer) { '<DIR>' } else { '{0,8:N0} KB' -f ($_.Length / 1KB) }
    Write-Host ("  {0,-26} {1}" -f $_.Name, $tag)
}
