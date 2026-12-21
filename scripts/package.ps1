#requires -Version 7.0
<#
.SYNOPSIS
    打包 TYChat 便携目录。

.DESCRIPTION
    两种模式：

      默认            客户端版（不含 Hub），会创建空的 ExPlugin 目录
      -HubPlugin      生成 Hub 插件目录，用于插件安装程序注入

    客户端结构：
      dist/TYChat/
        tychat.exe
        Qt6*.dll
        Uninstall.exe
        ExPlugin/            ← 空目录，插件装在这里

    Hub 插件结构：
      dist/TYChat-Hub-Plugin/
        plugin.json
        TYChat-backend.exe
        node/node.exe
        server/*.js

.PARAMETER QtDir
    Qt 套件目录。

.PARAMETER SkipBuild
    跳过重新编译。

.PARAMETER HubPlugin
    打包 Hub 插件（而不是客户端）。
#>
param(
    [string]$QtDir = 'D:\Qt\6.8.3\mingw_64',
    [switch]$SkipBuild,
    [switch]$HubPlugin,
    # 输出目录（默认 dist\TYChat-Hub-Plugin / dist\TYChat）
    # 用于目标目录被占用时换个位置打包
    [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot

# ---------------------------------------------------------------------------
# 模式一：Hub 插件
# ---------------------------------------------------------------------------
if ($HubPlugin) {
    $DistDir = if ($OutDir) { $OutDir } else { Join-Path $Root 'dist\TYChat-Hub-Plugin' }

    Write-Host '[1/3] 清理插件目录 ...' -ForegroundColor Cyan
    if (Test-Path $DistDir) {
        # settings\ 是运行期数据（配置、数据库、文件），不属于打包内容。
        # 先挪出去再清空，否则会连带删掉聊天记录。
        $keepSettings = Join-Path $DistDir 'settings'
        $stash = $null
        if (Test-Path $keepSettings) {
            $stash = Join-Path $env:TEMP ('tychat-hub-settings-' + [guid]::NewGuid().ToString('N'))
            Move-Item -LiteralPath $keepSettings -Destination $stash -Force
        }

        Remove-Item -Recurse -Force $DistDir
        New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

        if ($stash) {
            Move-Item -LiteralPath $stash -Destination (Join-Path $DistDir 'settings') -Force
            Write-Host '      （已保留 settings 运行数据）' -ForegroundColor DarkGray
        }
    } else {
        New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
    }

    Write-Host '[2/3] 拷贝插件文件 ...' -ForegroundColor Cyan

    $backend = Join-Path $Root 'client\build\client\bin\TYChat-backend.exe'
    if (-not (Test-Path $backend)) {
        throw "找不到 $backend，请先跑 build-client.ps1 -Backend"
    }
    Copy-Item $backend (Join-Path $DistDir 'TYChat-backend.exe')

    # 并行构建可能覆盖掉签名，打包时强制再签一次（证书已存在时是幂等的）
    $signer = Join-Path $PSScriptRoot 'sign.ps1'
    if (Test-Path $signer) {
        & $signer -Files (Join-Path $DistDir 'TYChat-backend.exe') 2>&1 | Out-Null
    }

    $NodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
    if (-not $NodeExe) { throw '找不到 node.exe' }
    $NodeDir = Join-Path $DistDir 'node'
    New-Item -ItemType Directory -Force -Path $NodeDir | Out-Null
    Copy-Item $NodeExe (Join-Path $NodeDir 'node.exe')

    $ServerSrc = Join-Path $Root 'hub'
    $ServerDst = Join-Path $DistDir 'server'
    New-Item -ItemType Directory -Force -Path $ServerDst | Out-Null
    Get-ChildItem -Path $ServerSrc -Filter '*.js' -File | ForEach-Object {
        Copy-Item $_.FullName (Join-Path $ServerDst $_.Name)
    }
    # XPR-Server 内核子目录（Kernel 代码，不是测试）
    $KernelSrc = Join-Path $ServerSrc 'kernel'
    if (Test-Path $KernelSrc) {
        Copy-Item $KernelSrc (Join-Path $ServerDst 'kernel') -Recurse -Force
    }
    # 服务端插件目录：SDK（hub 仓）+ 官方文件传输插件（plugins 仓）→ ServerExPlugin/
    $PluginDst = Join-Path $DistDir 'ServerExPlugin'
    New-Item -ItemType Directory -Force -Path $PluginDst | Out-Null
    $PluginSdkSrc = Join-Path $Root 'hub\ServerExPlugin\_sdk'
    if (Test-Path $PluginSdkSrc) {
        Copy-Item $PluginSdkSrc (Join-Path $PluginDst '_sdk') -Recurse -Force
    }
    $PluginToolSrc = Join-Path $Root 'plugins\file-transfer\server'
    if (Test-Path $PluginToolSrc) {
        Copy-Item $PluginToolSrc (Join-Path $PluginDst 'FileTransferServerTool') -Recurse -Force
    }
    Copy-Item (Join-Path $Root 'hub\package.json') (Join-Path $DistDir 'package.json')

    # 插件清单（含 UI 注入声明）
    # menuTitle：本插件的菜单项不进「服务」菜单，而是单独组成顶级菜单「服务端」
    $manifest = [ordered]@{
        apiVersion  = 1
        id          = 'hub'
        name        = 'TYChat 服务端'
        version     = '0.1.0'
        type        = 'server'
        entry       = 'TYChat-backend.exe'
        runtime     = [ordered]@{
            type  = 'process'
            entry = 'TYChat-backend.exe'
            stdio = 'rpc'
        }
        description   = '内置 Hub，让本机成为聊天服务器'
        author        = 'neolxsky'
        permissions   = @('Notify')
        subscriptions = @('AppReady')
        ui          = [ordered]@{
            menuTitle = '服务端'
            menu      = @(
                [ordered]@{ label = '启动服务端'; action = 'launch' }
                [ordered]@{ label = '停止服务端'; action = 'stop' }
                [ordered]@{ label = '重启服务端'; action = 'restart' }
                [ordered]@{ label = '-'; action = 'separator' }
                [ordered]@{ label = '运行状态…'; action = 'status' }
                [ordered]@{ label = '-'; action = 'separator' }
                [ordered]@{ label = '打开数据目录'; action = 'open'; target = '%APPDATA%\TYChat' }
                [ordered]@{ label = '打开插件目录'; action = 'open'; target = '%PLUGINDIR%' }
            )
            statusFile = '%APPDATA%\TYChat\hub.state'
            panel = [ordered]@{ title = '服务端'; file = 'panel.html' }
        }
    }

    $manifest | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $DistDir 'plugin.json') -Encoding utf8

    # 侧栏面板
    $panel = @'
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
  body { font-family: "Microsoft YaHei UI", sans-serif; font-size: 12px; color: #333; margin: 12px; }
  h3 { margin: 0 0 10px 0; font-size: 14px; }
  p { margin: 8px 0; line-height: 1.6; }
  ul { margin: 8px 0 8px 18px; padding: 0; line-height: 1.8; }
  code { background: #f2f3f5; padding: 1px 4px; border-radius: 3px; }
  .hint { color: #888; font-size: 11px; margin-top: 14px; }
</style>
</head>
<body>
  <h3>TYChat 服务端</h3>
  <p>点击顶部菜单 <b>服务端 → 启动服务端</b> 开始。</p>
  <ul>
    <li>首次启动会询问名称、端口、邀请码</li>
    <li>启动后同事用客户端连接本机 IP</li>
    <li>「服务端」菜单里可以停止、重启、查看运行状态</li>
    <li>关闭服务端窗口即停止服务</li>
  </ul>
  <p class="hint">聊天记录保存在 <code>%APPDATA%\TYChat\tychat.db</code></p>
</body>
</html>
'@
    Set-Content -Path (Join-Path $DistDir 'panel.html') -Value $panel -Encoding utf8

    Write-Host '[3/3] 完成 ...' -ForegroundColor Cyan
    $total = (Get-ChildItem -Path $DistDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
    Write-Host ''
    Write-Host ("Hub 插件目录: {0}" -f $DistDir) -ForegroundColor Green
    Write-Host ("总大小: {0:N1} MB" -f ($total / 1MB))
    return
}

# ---------------------------------------------------------------------------
# 模式二：客户端
# ---------------------------------------------------------------------------
$ExeSrc  = Join-Path $Root 'client\build\client\bin\tychat.exe'
$DistDir = if ($OutDir) { $OutDir } else { Join-Path $Root 'dist\TYChat' }

if (-not $SkipBuild) {
    Write-Host '[1/6] 编译客户端 ...' -ForegroundColor Cyan
    & (Join-Path $Root 'client\scripts\build-client.ps1')
    if (-not (Test-Path $ExeSrc)) { throw "编译后仍找不到 $ExeSrc" }
} else {
    Write-Host '[1/6] 跳过编译' -ForegroundColor DarkGray
    if (-not (Test-Path $ExeSrc)) { throw "找不到 $ExeSrc，请先跑 build-client.ps1" }
}

$WindeployQt = Join-Path $QtDir 'bin\windeployqt.exe'
if (-not (Test-Path $WindeployQt)) { throw "缺少 windeployqt: $WindeployQt" }

# ---------------------------------------------------------------------------
Write-Host '[2/6] 在 ASCII 暂存目录部署 Qt 依赖 ...' -ForegroundColor Cyan
$Stage = Join-Path $env:TEMP 'tychat-deploy'
if (Test-Path $Stage) { Remove-Item -Recurse -Force $Stage }
New-Item -ItemType Directory -Force -Path $Stage | Out-Null

# 并行构建可能覆盖掉签名，打包前强制再签一次
$signer = Join-Path $PSScriptRoot 'sign.ps1'
if (Test-Path $signer) {
    & $signer -Files $ExeSrc 2>&1 | Out-Null
}

Copy-Item $ExeSrc (Join-Path $Stage 'tychat.exe')

$deployArgs = @(
    '--release',
    '--no-translations',
    '--no-system-d3d-compiler',
    '--no-opengl-sw',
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

# 清掉运行时可能被第三方输入法注入写进来的日志
$junk = @('debug.log', '*.log', '*.pdb', '*.ilk', '*.exp', '*.lib')
foreach ($pattern in $junk) {
    Get-ChildItem -Path $DistDir -Filter $pattern -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
Write-Host '[4/6] 创建 ExPlugin 目录 ...' -ForegroundColor Cyan
$pluginDir = Join-Path $DistDir 'ExPlugin'
New-Item -ItemType Directory -Force -Path $pluginDir | Out-Null

# 内置官方插件：插件管理器
$builtinDir = Join-Path $pluginDir 'ExPluginManager'
New-Item -ItemType Directory -Force -Path $builtinDir | Out-Null
$builtinManifest = [ordered]@{
    apiVersion  = 1
    id          = 'ExPluginManager'
    name        = '插件管理'
    version     = '1.0.0'
    type        = 'builtin'
    entry       = ''
    description = '管理已安装的插件：查看、启用/禁用、备份、还原、删除、安装'
    author      = 'neolxsky'
    ui          = [ordered]@{
        panel = [ordered]@{ title = '插件'; type = 'plugin-manager' }
    }
}
$builtinManifest | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $builtinDir 'plugin.json') -Encoding utf8

$readme = @'
TYChat 插件目录

服务端（Hub）等附加功能以插件形式放在这里。

安装 Hub：
  运行 TYChat-Hub-Setup.exe，它会自动把 hub 插件安装到本目录。

手动安装：
  把插件目录（含 plugin.json）整个拷进来即可，例如：
    ExPlugin\hub\plugin.json

管理插件（推荐）：
  打开 TYChat → 右侧「插件」标签页（由内置插件 ExPluginManager 提供），
  可列出、启用/禁用、备份、还原、删除、安装插件，不用手动动文件。

卸载插件：
  删掉对应的子目录，或在「插件」页里点删除。

注意：
  ExPluginManager 是内置插件，不能删除或禁用。

插件规范见安装目录外的 docs\plugin.md。
'@
Set-Content -Path (Join-Path $pluginDir 'README.txt') -Value $readme -Encoding utf8

# 独立卸载器
$uninstaller = Join-Path $Root 'client\build\client\bin\Uninstall.exe'
if (Test-Path $uninstaller) {
    Copy-Item $uninstaller (Join-Path $DistDir 'Uninstall.exe') -Force
    Write-Host '      已加入 Uninstall.exe'
} else {
    Write-Host '      [警告] 找不到 Uninstall.exe，请先跑 build-installer.ps1 -Uninstaller' -ForegroundColor Yellow
}

# ---------------------------------------------------------------------------
Write-Host '[5/6] 校验插件框架 ...' -ForegroundColor Cyan
Write-Host '      ExPlugin 已就绪（当前为空，等待安装插件）'

# JS 插件 SDK：随包分发，插件作者复制 sdk/node/xpr.cjs 到自己的插件目录即可用
$sdkSrc = Join-Path $Root 'sdk'
if (Test-Path $sdkSrc) {
    $sdkDst = Join-Path $DistDir 'sdk\node'
    New-Item -ItemType Directory -Force -Path $sdkDst | Out-Null
    Get-ChildItem -Path $sdkSrc -File | ForEach-Object {
        Copy-Item $_.FullName (Join-Path $sdkDst $_.Name) -Force
    }
    Write-Host '      JS 插件 SDK 已随包分发（sdk/node/xpr.cjs）'
} else {
    Write-Host '      [警告] 找不到 sdk\node，跳过 SDK 分发' -ForegroundColor Yellow
}

# ---------------------------------------------------------------------------
Write-Host '[6/6] 统计 ...' -ForegroundColor Cyan
$total = (Get-ChildItem -Path $DistDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
$count = (Get-ChildItem -Path $DistDir -Recurse -File | Measure-Object).Count

Write-Host ''
Write-Host ("客户端目录: {0}" -f $DistDir) -ForegroundColor Green
Write-Host ("文件数    : {0}" -f $count)
Write-Host ("总大小    : {0:N1} MB" -f ($total / 1MB))
Write-Host ''
Write-Host '顶层内容:'
Get-ChildItem -Path $DistDir | Sort-Object Name | ForEach-Object {
    $tag = if ($_.PSIsContainer) { '<DIR>' } else { '{0,8:N0} KB' -f ($_.Length / 1KB) }
    Write-Host ("  {0,-26} {1}" -f $_.Name, $tag)
}
