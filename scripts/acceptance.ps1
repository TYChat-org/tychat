#requires -Version 7.0
<#
.SYNOPSIS
    TYChat 最终验收：服务端测试 → 客户端测试 → 跨语言联调 → 安装包检查。

.EXAMPLE
    pwsh -NoProfile -File scripts\acceptance.ps1
#>
param(
    [string]$QtDir    = 'D:\Qt\6.8.3\mingw_64',
    [string]$MingwDir = 'D:\Qt\Tools\mingw1310_64'
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$results = [System.Collections.Generic.List[object]]::new()

function Report([string]$name, [bool]$ok, [string]$detail) {
    $results.Add([pscustomobject]@{ 检查项 = $name; 结果 = $(if ($ok) { '通过' } else { '失败' }); 说明 = $detail })
    $color = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1}  {2}" -f $(if ($ok) { 'OK' } else { '!!' }), $name, $detail) -ForegroundColor $color
}

$hubProc = $null

try {
    # =======================================================================
    Write-Host ''
    Write-Host '=== 1/5 服务端测试 ===' -ForegroundColor Cyan
    node --no-warnings --test --test-isolation=none "hub/test/*.test.js" "integration/test/*.test.js" 2>&1 |
        Select-String -Pattern '^ℹ (tests|pass|fail)' | ForEach-Object { Write-Host ('   ' + $_.Line) }
    $serverOk = ($LASTEXITCODE -eq 0)
    Report '服务端测试' $serverOk $(if ($serverOk) { '全过' } else { '存在失败用例' })

    # =======================================================================
    Write-Host ''
    Write-Host '=== 2/5 客户端测试 ===' -ForegroundColor Cyan
    $env:PATH = (Join-Path $QtDir 'bin') + ';' + (Join-Path $MingwDir 'bin') + ';' + $env:PATH
    $env:QT_PLUGIN_PATH = Join-Path $QtDir 'plugins'
    $env:QT_QPA_PLATFORM = 'offscreen'
    $env:QT_QPA_FONTDIR = 'C:/Windows/Fonts'

    $env:TYCHAT_DIST_DIR = Join-Path $Root 'dist'
    $testsExe = Join-Path $Root 'client\build\client\bin\tychat-tests.exe'
    if (-not (Test-Path $testsExe)) {
        Report '客户端测试' $false '找不到 tychat-tests.exe，请先跑 build-all.ps1'
    } else {
        $out = & $testsExe 2>&1
        $out | Select-String -Pattern '^\[|总计' | ForEach-Object { Write-Host ('   ' + $_.Line) }
        $clientOk = ($LASTEXITCODE -eq 0)
        $total = 0
        foreach ($line in $out) {
            if ("$line" -match '通过 (\d+) 项') { $total += [int]$Matches[1] }
        }
        Report '客户端测试' $clientOk $(if ($clientOk) { "$total 项" } else { '存在失败用例' })
    }

    # 插件契约一致性：代码里的方法名必须都写在 protocol/docs/plugin-api.md 里
    $contractScript = Join-Path $Root 'protocol\scripts\check-contract.mjs'
    if (Test-Path $contractScript) {
        $contractOut = & node $contractScript 2>&1
        $contractOk = ($LASTEXITCODE -eq 0)
        Report '插件契约一致性' $contractOk $(if ($contractOk) { '方法名与文档一致' } else { ($contractOut -join ' ') })
    }

    # =======================================================================
    Write-Host ''
    Write-Host '=== 3/5 跨语言联调（Node Hub ↔ C++ 客户端）===' -ForegroundColor Cyan
    $probe = Join-Path $Root 'client\build\client\bin\tychat-probe.exe'
    $nodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source

    if (-not (Test-Path $probe) -or -not $nodeExe) {
        Report '跨语言联调' $false '缺少 probe 或 node'
    } else {
        $db = Join-Path $Root 'build\tmp\acceptance.db'
        Remove-Item "$db*" -Force -ErrorAction SilentlyContinue
        New-Item -ItemType Directory -Force -Path (Split-Path $db) | Out-Null

        $hubProc = Start-Process -FilePath $nodeExe -PassThru -WindowStyle Hidden `
            -ArgumentList '--no-warnings', 'hub/hub.js', '--port', '18700', '--db', $db,
                          '--invite', 'ACC123', '--name', '验收中心'
        Start-Sleep -Seconds 3

        $probeOut = & $probe --host 127.0.0.1 --port 18700 --invite ACC123 --name 验收探针 --send '验收消息' 2>&1
        $probeExit = $LASTEXITCODE
        $probeOut | Select-String -Pattern '登录成功|确认 ack|收到消息|✗' | ForEach-Object { Write-Host ('   ' + $_.Line) }

        $loginOk = [bool]($probeOut | Select-String -Pattern '登录成功')
        $ackOk = [bool]($probeOut | Select-String -Pattern '确认 ack')
        Report '跨语言联调' ($probeExit -eq 0 -and $loginOk -and $ackOk) `
            "握手+鉴权+发送+确认 (exit=$probeExit)"

        # 文件传输链路：登录 → 上传 → 下载 → SHA-256 校验
        $filetest = Join-Path $Root 'client\build\client\bin\tychat-filetest.exe'
        if (Test-Path $filetest) {
            $tmpDir = Join-Path $Root 'build\tmp\filetest'
            New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
            $ftOut = & $filetest --host 127.0.0.1 --port 18700 --invite ACC123 --name 验收文件 --size 131072 --tmp $tmpDir 2>&1
            $ftExit = $LASTEXITCODE
            $ftOut | Select-String -Pattern '上传完成|SHA-256|下载完成|端到端|✗' | ForEach-Object { Write-Host ('   ' + $_.Line) }
            Report '文件传输联调' ($ftExit -eq 0 -and [bool]($ftOut | Select-String -Pattern '端到端通过')) `
                "上传+下载+SHA-256 校验 (exit=$ftExit)"
        } else {
            Report '文件传输联调' $false '缺少 tychat-filetest.exe'
        }

        Stop-Process -Id $hubProc.Id -Force -ErrorAction SilentlyContinue
        $hubProc = $null
    }

    # =======================================================================
    Write-Host ''
    Write-Host '=== 4/5 安装包检查 ===' -ForegroundColor Cyan
    $setup = Join-Path $Root 'dist\TYChat-Setup-0.1.0.exe'
    if (Test-Path $setup) {
        $size = (Get-Item $setup).Length / 1MB
        Report '安装包存在' $true ('{0:N1} MB' -f $size)
    } else {
        Report '安装包存在' $false '未找到 dist\TYChat-Setup-0.1.0.exe'
    }

    $portable = Join-Path $Root 'dist\TYChat\tychat.exe'
    if (Test-Path $portable) {
        Report '便携目录存在' $true 'dist\TYChat'
    } else {
        Report '便携目录存在' $false '缺少 dist\TYChat\tychat.exe'
    }

    # =======================================================================
    Write-Host ''
    Write-Host '=== 5/5 便携版自包含检查 ===' -ForegroundColor Cyan
    if (Test-Path $portable) {
        $oldPath = $env:PATH
        try {
            # 只留系统目录，确认不依赖 Qt/MinGW 环境
            $env:PATH = 'C:\Windows\System32;C:\Windows'
            $p = Start-Process -FilePath $portable -ArgumentList '-platform', 'offscreen' -PassThru
            Start-Sleep -Seconds 3
            $alive = -not $p.HasExited
            if ($alive) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            Report '便携版独立运行' $alive '最小 PATH 下启动'
        } finally {
            $env:PATH = $oldPath
        }
    }

} finally {
    if ($hubProc -and -not $hubProc.HasExited) {
        Stop-Process -Id $hubProc.Id -Force -ErrorAction SilentlyContinue
    }
}

# ===========================================================================
Write-Host ''
Write-Host ('═' * 62) -ForegroundColor Cyan
Write-Host '  验收结果' -ForegroundColor Cyan
Write-Host ('═' * 62) -ForegroundColor Cyan

$results | Format-Table -AutoSize | Out-String | Write-Host

$failed = @($results | Where-Object { $_.结果 -eq '失败' })
if ($failed.Count -eq 0) {
    Write-Host "全部 $($results.Count) 项通过 ✓" -ForegroundColor Green
    exit 0
} else {
    Write-Host "$($failed.Count) 项失败" -ForegroundColor Red
    exit 1
}
