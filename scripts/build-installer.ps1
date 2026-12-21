#requires -Version 7.0
<#
.SYNOPSIS
    用 C# 编译 TYChat 安装器（不依赖 NSIS / Inno / 外部运行时）。

.DESCRIPTION
    流程：
      1. 把 dist\TYChat 压成 payload.zip
      2. 作为内嵌资源编进 TYChatSetup.cs
      3. 产出 dist\TYChat-Setup-0.1.0.exe

    为什么不写 %TEMP%：
      本机 %TEMP% 被限制为只读，NSIS/Inno 的安装器启动时解压自身必然失败。
      这个安装器直接从自身读取 zip 并解压到目标目录，全程不碰 TEMP。
#>
param(
    [string]$DistDir = '',
    [string]$OutFile = '',
    # 生成独立的 Uninstall.exe：不内嵌 payload，使用红色卸载图标
    [switch]$Uninstaller,
    # 生成 Hub 插件安装程序
    [switch]$Hub,
    # 生成官方插件安装管理器（内嵌 hub / ExPluginManager 的 .xprplugin）
    [switch]$OfficialPlugins
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot

# 自包含单文件发布（-r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true）：
# 目标机无需 .NET 10 Desktop Runtime；需要 NuGet 可达或缓存里有 10.x runtime packs（2026-12-21 实测可达）。
# 注意：不要启用 EnableCompressionInSingleFile —— 压缩后的 bundle 无法被安装管理器的 /probe、/import 扫描识别。
# 把 publish 目录里的文件复制到目标目录。apphost 按内嵌的程序集名（=$assemblyName）找
# <assemblyName>.runtimeconfig.json / .deps.json / .dll，所以它们必须保留原名；
# 只有 exe 本身换成 $outExe 的文件名（apphost 改名不影响它找哪个 dll）。
function Copy-PublishDir([string]$pubDir, [string]$assemblyName, [string]$outExe) {
    $outDir = Split-Path -Parent $outExe
    if (-not $outDir) { $outDir = '.' }
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $exeName = [IO.Path]::GetFileName($outExe)
    Get-ChildItem -LiteralPath $pubDir -File | ForEach-Object {
        $name = $_.Name
        if ($name -ieq ($assemblyName + '.exe')) { $name = $exeName }
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $outDir $name) -Force
    }
}

# ---------------------------------------------------------------------------
# 官方插件安装管理器：内嵌官方插件的 .xprplugin，独立编译
# ---------------------------------------------------------------------------
if ($OfficialPlugins) {
    $mgrOut = if ($OutFile) { $OutFile } else { Join-Path $Root 'dist\TYChat-OfficialPlugins-Setup.exe' }
    $work   = Join-Path $Root 'build\installer-official-plugins'
    New-Item -ItemType Directory -Force -Path $work | Out-Null

    $node = (Get-Command node -ErrorAction SilentlyContinue).Source
    if (-not $node) { throw '找不到 node（打包官方插件需要）' }
    $packer = Join-Path $Root 'sdk\xprpack.cjs'
    $hubSrc = Join-Path $Root 'dist\TYChat-Hub-Plugin'
    $mgrSrc = Join-Path $Root 'dist\TYChat\ExPlugin\ExPluginManager'

    if (-not (Test-Path $hubSrc)) { throw "找不到 $hubSrc（请先跑 package.ps1 -HubPlugin）" }
    if (-not (Test-Path $mgrSrc)) { throw "找不到 $mgrSrc（请先跑 package.ps1）" }

    Write-Host '[1/3] 打包官方插件 ...' -ForegroundColor Cyan
    $hubPkg = Join-Path $work 'hub.xprplugin'
    $mgrPkg = Join-Path $work 'ExPluginManager.xprplugin'

    & $node $packer $hubSrc -o $hubPkg | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '打包 hub 插件失败' }
    & $node $packer $mgrSrc -o $mgrPkg | Out-Null
    if ($LASTEXITCODE -ne 0) { throw '打包 ExPluginManager 插件失败' }

    Write-Host '[2/3] 编译安装管理器 ...' -ForegroundColor Cyan
    $env:TEMP = Join-Path $Root 'build\tmp\csc-temp'
    $env:TMP  = $env:TEMP
    New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null

    # .NET 10 SDK 风格项目：dotnet publish → 单文件 exe（框架依赖：目标机需 .NET 10 Desktop Runtime；内嵌官方插件包）
    $dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue).Source
    if (-not $dotnet) { throw '找不到 dotnet（需要 .NET 10 SDK）' }
    $env:DOTNET_CLI_HOME = Join-Path $Root 'build\tmp\dotnet-home'
    New-Item -ItemType Directory -Force -Path $env:DOTNET_CLI_HOME | Out-Null
    $pubDir = Join-Path $work 'publish'
    if (Test-Path $pubDir) { Remove-Item $pubDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $pubDir | Out-Null
    $icon = Join-Path $Root 'installer\csharp\setup.ico'
    $proj = Join-Path $Root 'installer\csharp\OfficialPluginsSetup.csproj'
    $pubArgs = @(
        'publish', $proj, '-c', 'Release', '-f', 'net10.0-windows',
        '-r', 'win-x64', '--self-contained', 'true',
        '-p:PublishSingleFile=true', '-p:IncludeNativeLibrariesForSelfExtract=true',
        '-p:DebugType=none', '-p:DebugSymbols=false', '-p:RestoreIgnoreFailedSources=true',
        "-p:HubPkgZip=$hubPkg", "-p:ManagerPkgZip=$mgrPkg",
        '-o', $pubDir, '-nologo'
    )
    if (Test-Path $icon) { $pubArgs += "-p:AppIcon=$icon" }
    & $dotnet @pubArgs
    if ($LASTEXITCODE -ne 0) { throw "dotnet publish 失败（退出码 $LASTEXITCODE）" }
    if (-not (Test-Path (Join-Path $pubDir 'OfficialPluginsSetup.exe'))) { throw "发布后找不到 $pubDir\OfficialPluginsSetup.exe" }
    Copy-PublishDir $pubDir 'OfficialPluginsSetup' $mgrOut

    Write-Host '[3/3] 完成 ...' -ForegroundColor Cyan
    $size = (Get-Item $mgrOut).Length / 1MB
    Write-Host ''
    Write-Host ("安装管理器: {0}  ({1:N1} MB)" -f $mgrOut, $size) -ForegroundColor Green
    Write-Host '双击运行打开图形界面；命令行参数用 /help 查看完整说明'
    return
}

if ($Hub) {
    $PayloadDir  = if ($DistDir) { $DistDir } else { Join-Path $Root 'dist\TYChat-Hub-Plugin' }
    $PayloadName = 'TYCHAT_HUB_PAYLOAD'
    $SrcFile     = Join-Path $Root 'installer\csharp\HubSetup.cs'
    $OutExe      = if ($OutFile) { $OutFile } else { Join-Path $Root 'dist\TYChat-Hub-Setup.exe' }
    $WorkDir     = Join-Path $Root 'build\installer-hub'
} else {
    $PayloadDir  = if ($DistDir) { $DistDir } else { Join-Path $Root 'dist\TYChat' }
    $PayloadName = 'TYCHAT_PAYLOAD'
    $SrcFile     = Join-Path $Root 'installer\csharp\TYChatSetup.cs'
    $OutExe      = if ($OutFile) { $OutFile } else { Join-Path $Root 'dist\TYChat-Setup-0.1.0.exe' }
    $WorkDir     = Join-Path $Root 'build\installer'
}

$ZipPath = Join-Path $WorkDir 'payload.zip' 

$dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue).Source
if (-not $dotnet) { throw '找不到 dotnet（需要 .NET 10 SDK）' }
$env:DOTNET_CLI_HOME = Join-Path $Root 'build\tmp\dotnet-home'
New-Item -ItemType Directory -Force -Path $env:DOTNET_CLI_HOME | Out-Null
if (-not (Test-Path $PayloadDir)) { throw "找不到待打包目录: $PayloadDir（请先跑 package.ps1）" }
if (-not (Test-Path $SrcFile)) { throw "找不到源码: $SrcFile" }

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

# 受限环境（如 DSH 沙箱）的系统 TEMP 只读：统一指到工作区内（NuGet/dotnet 临时文件也用它）
$env:TEMP = Join-Path $Root 'build\tmp\dotnet-temp'
$env:TMP  = $env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null

# ---------------------------------------------------------------------------
if ($Uninstaller) {
    Write-Host '[1/3] 卸载器模式：不内嵌 payload' -ForegroundColor Yellow
} else {
    Write-Host '[1/3] 压缩程序文件 ...' -ForegroundColor Cyan
    if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # 手动建 zip 而不是 CreateFromDirectory：要排除 settings\（插件运行期数据），
    # 否则安装包里会带上别人的配置和聊天记录。
    $prefixLen = $PayloadDir.TrimEnd('\', '/').Length + 1
    $zip = [System.IO.Compression.ZipFile]::Open(
        $ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Get-ChildItem -Path $PayloadDir -Recurse -File | ForEach-Object {
            $rel = $_.FullName.Substring($prefixLen).Replace('\', '/')
            if ($rel -like 'settings/*') { return }
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip, $_.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal)
        }
    } finally {
        $zip.Dispose()
    }

    $zipSize = (Get-Item $ZipPath).Length / 1MB
    Write-Host ("      payload.zip: {0:N1} MB" -f $zipSize)
}

# ---------------------------------------------------------------------------
Write-Host '[2/3] 编译安装器 ...' -ForegroundColor Cyan

# .NET 10 SDK 风格项目：dotnet publish → 单文件 exe（框架依赖：目标机需 .NET 10 Desktop Runtime；内嵌 payload）
$proj = if ($Hub) { Join-Path $Root 'installer\csharp\HubSetup.csproj' } else { Join-Path $Root 'installer\csharp\TYChatSetup.csproj' }
$assemblyName = if ($Hub) { 'HubSetup' } else { 'TYChatSetup' }
$pubDir = Join-Path $WorkDir 'publish'
if (Test-Path $pubDir) { Remove-Item $pubDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $pubDir | Out-Null
$iconFile = Join-Path $Root ('installer\csharp\' + $(if ($Uninstaller) { 'setup-uninstall.ico' } else { 'setup.ico' }))
$pubArgs = @(
    'publish', $proj, '-c', 'Release', '-f', 'net10.0-windows',
    '-r', 'win-x64', '--self-contained', 'true',
    '-p:PublishSingleFile=true', '-p:IncludeNativeLibrariesForSelfExtract=true',
    '-p:DebugType=none', '-p:DebugSymbols=false', '-p:RestoreIgnoreFailedSources=true',
    '-o', $pubDir, '-nologo'
)
if (-not $Uninstaller) {
    $pubArgs += "-p:PayloadZip=$ZipPath"
    $pubArgs += "-p:PayloadName=$PayloadName"
}
if (Test-Path $iconFile) { $pubArgs += "-p:AppIcon=$iconFile" }
& $dotnet @pubArgs
if ($LASTEXITCODE -ne 0) { throw "dotnet publish 失败（退出码 $LASTEXITCODE）" }

if (-not (Test-Path (Join-Path $pubDir ($assemblyName + '.exe')))) { throw "发布后找不到 $pubDir\$assemblyName.exe" }
Copy-PublishDir $pubDir $assemblyName $OutExe

# ---------------------------------------------------------------------------
Write-Host '[3/3] 完成 ...' -ForegroundColor Cyan
if (-not (Test-Path $OutExe)) { throw "编译后找不到 $OutExe" }

$exeSize = (Get-Item $OutExe).Length / 1MB
Write-Host ''
Write-Host ("安装器: {0}  ({1:N1} MB)" -f $OutExe, $exeSize) -ForegroundColor Green
Write-Host '双击运行即可；静默安装用 /S，卸载用 /uninstall'
