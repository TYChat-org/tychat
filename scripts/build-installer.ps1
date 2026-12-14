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
    [switch]$Hub
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot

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

$Csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$NetDir = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319'

if (-not (Test-Path $Csc)) { throw "找不到 C# 编译器: $Csc" }
if (-not (Test-Path $PayloadDir)) { throw "找不到待打包目录: $PayloadDir（请先跑 package.ps1）" }
if (-not (Test-Path $SrcFile)) { throw "找不到源码: $SrcFile" }

New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

# csc 需要可写的 %TEMP%；某些受限环境（如 DSH 沙箱）的系统 TEMP 是只读的，
# 这里统一指到工作区内，保证编译稳定。
$env:TEMP = Join-Path $Root 'build\tmp\csc-temp'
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

$refs = @(
    'System.dll'
    'System.Core.dll'
    'System.Drawing.dll'
    'System.Windows.Forms.dll'
    'System.IO.Compression.dll'
    'System.IO.Compression.FileSystem.dll'
) | ForEach-Object { '/r:' + (Join-Path $NetDir $_) }

$cscArgs = @(
    '/nologo'
    '/target:winexe'
    '/optimize+'
    ('/out:' + $OutExe)
    # 卸载器不嵌 payload；安装器嵌入 zip
    $(if ($Uninstaller) { '' } else { '/resource:' + $ZipPath + ',' + $PayloadName })
    ('/win32icon:' + (Join-Path $Root ('installer\csharp\' + $(if ($Uninstaller) { 'setup-uninstall.ico' } else { 'setup.ico' }))))
    ('/win32manifest:' + (Join-Path $Root 'installer\csharp\app.manifest'))
) + $refs + @($SrcFile)

# 没有图标就跳过，避免编译失败
if (-not (Test-Path (Join-Path $Root ('installer\csharp\' + $(if ($Uninstaller) { 'setup-uninstall.ico' } else { 'setup.ico' }))))) {
    $cscArgs = $cscArgs | Where-Object { $_ -notlike '/win32icon:*' }
}
if (-not (Test-Path (Join-Path $Root 'installer\csharp\app.manifest'))) {
    $cscArgs = $cscArgs | Where-Object { $_ -notlike '/win32manifest:*' }
}

# 过滤掉空字符串（卸载器模式下 /resource 项为空）
$cscArgs = $cscArgs | Where-Object { $_ -ne '' -and $null -ne $_ }

& $Csc @cscArgs
if ($LASTEXITCODE -ne 0) { throw "C# 编译失败（退出码 $LASTEXITCODE）" }

# ---------------------------------------------------------------------------
Write-Host '[3/3] 完成 ...' -ForegroundColor Cyan
if (-not (Test-Path $OutExe)) { throw "编译后找不到 $OutExe" }

$exeSize = (Get-Item $OutExe).Length / 1MB
Write-Host ''
Write-Host ("安装器: {0}  ({1:N1} MB)" -f $OutExe, $exeSize) -ForegroundColor Green
Write-Host '双击运行即可；静默安装用 /S，卸载用 /uninstall'
