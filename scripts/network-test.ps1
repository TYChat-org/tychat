#requires -Version 7.0
<#
.SYNOPSIS
    TYChat 网络连通性测试：多 IP 连接、跨 IP 互聊、绑定隔离、UDP 发现。

.DESCRIPTION
    全部在同一台机器上完成。用到的技巧：
      - 本机多个网卡（真实 LAN / VMware / vEthernet）各有独立 IPv4，可当"不同主机"
      - Windows 的 127.0.0.0/8 整段都是回环，127.0.0.2 可模拟第二台主机
      - Hub 的 --bind 参数可以只监听某个网卡，用来验证绑定隔离

    注意：这仍然不是真正的跨物理机器测试。真机联调需要两台电脑，
    脚本末尾会打印手工测试清单。

.EXAMPLE
    pwsh -NoProfile -File scripts\network-test.ps1
#>
param(
    [string]$QtDir    = 'D:\Qt\6.8.3\mingw_64',
    [string]$MingwDir = 'D:\Qt\Tools\mingw1310_64',
    [int]$Port        = 18810
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$Root     = Split-Path -Parent $PSScriptRoot
$Probe    = Join-Path $Root 'client\build\client\bin\tychat-probe.exe'
$HubJs    = Join-Path $Root 'hub\hub.js'
$TmpDir   = Join-Path $Root 'build\tmp'
$Results  = [System.Collections.Generic.List[object]]::new()

New-Item -ItemType Directory -Force -Path $TmpDir | Out-Null

function Record([string]$name, [bool]$ok, [string]$detail) {
    $Results.Add([pscustomobject]@{ 场景 = $name; 结果 = $(if ($ok) { '通过' } else { '失败' }); 说明 = $detail })
    $c = if ($ok) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1}  —  {2}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $detail) -ForegroundColor $c
}

$nodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $nodeExe) { throw '找不到 node.exe' }
if (-not (Test-Path $Probe)) { throw "找不到 $Probe，请先跑 client/scripts/build-client.ps1 -Tool" }

$x64 = Join-Path $QtDir 'bin'
$mingw = Join-Path $MingwDir 'bin'
$env:PATH = $x64 + ';' + $mingw + ';' + $env:PATH
$env:QT_PLUGIN_PATH = Join-Path $QtDir 'plugins'

# ---------------------------------------------------------------------------
# 收集本机可用的 IPv4
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '=== 本机网络接口 ===' -ForegroundColor Cyan

$ips = @()
$env:TYCHAT_JSON = (& $nodeExe -e @'
const os = require('os');
const out = [];
for (const [name, addrs] of Object.entries(os.networkInterfaces())) {
  for (const a of addrs || []) {
    if (a.family === 'IPv4' && !a.internal) {
      out.push({ iface: name, ip: a.address, mask: a.netmask });
    }
  }
}
console.log(JSON.stringify(out));
'@)
$ips = $env:TYCHAT_JSON | ConvertFrom-Json

foreach ($i in $ips) {
    Write-Host ("  {0,-38} {1}" -f $i.iface, $i.ip)
}

$lanIp = ($ips | Where-Object { $_.ip -like '192.168.*' -and $_.iface -notlike '*VMware*' } | Select-Object -First 1).ip
$vmIp = ($ips | Where-Object { $_.iface -like '*VMware*' } | Select-Object -First 1).ip

Write-Host ''
Write-Host ("选用: LAN=$lanIp  VM=$vmIp") -ForegroundColor DarkGray

function Start-Hub {
    param([string]$Bind = '0.0.0.0', [int]$P = $Port, [string]$Invite = 'NET123', [string]$Tag = 'x')
    $db = Join-Path $TmpDir "net-$Tag.db"
    Remove-Item "$db*" -Force -ErrorAction SilentlyContinue
    return Start-Process -FilePath $nodeExe -PassThru -WindowStyle Hidden `
        -ArgumentList '--no-warnings', $HubJs, '--port', "$P", '--bind', $Bind,
                      '--db', $db, '--invite', $Invite
}

function Stop-Hub($proc) {
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}

function Invoke-Probe([string]$host_, [int]$port_, [string]$invite = 'NET123', [string]$name = 'probe') {
    $out = & $Probe --host $host_ --port "$port_" --invite $invite --name $name --timeout 4000 2>&1
    return @{ exit = $LASTEXITCODE; out = ($out -join "`n"); ok = [bool]($out | Select-String -Pattern '登录成功') }
}

# ===========================================================================
Write-Host ''
Write-Host '=== 1. 不同 IP 连接同一 Hub ===' -ForegroundColor Cyan
$hub = Start-Hub -Tag 'multi'
Start-Sleep -Seconds 3
try {
    $targets = @(
        @{ ip = '127.0.0.1'; desc = '回环' },
        @{ ip = '127.0.0.2'; desc = '回环段第二地址' }
    )
    if ($lanIp) { $targets += @{ ip = $lanIp; desc = '真实局域网' } }
    if ($vmIp)  { $targets += @{ ip = $vmIp;  desc = 'VMware 虚拟网卡' } }

    foreach ($t in $targets) {
        $r = Invoke-Probe -host_ $t.ip -port_ $Port -name ("P-" + $t.ip)
        Record "连接 $($t.ip) ($($t.desc))" $r.ok $t.desc
    }
} finally { Stop-Hub $hub }

# ===========================================================================
Write-Host ''
Write-Host '=== 2. 跨 IP 客户端互发消息 ===' -ForegroundColor Cyan
$hub = Start-Hub -Tag 'chat'
Start-Sleep -Seconds 3
try {
    $script = Join-Path $TmpDir 'cross-ip.mjs'
    @'
import { TestClient } from '../../hub/test/helpers/test-client.js';

const PORT = Number(process.argv[2]);
const LAN = process.argv[3];
const INVITE = 'NET123';

const a = new TestClient(PORT, '127.0.0.1');
const b = new TestClient(PORT, LAN);
const c = new TestClient(PORT, '127.0.0.2');

const okA = await a.login('Alice', INVITE);
const okB = await b.login('Bob', INVITE);
await c.login('Carol', INVITE);

a.sendEnv({ type: 'chat.send', to: '#general', body: { kind: 'text', text: 'group-hello' } });
const rb = await b.waitFor('chat.recv', 4000);
const rc = await c.waitFor('chat.recv', 4000);

await a.waitFor('chat.recv', 4000); // 消费自己的群聊回显

b.sendEnv({ type: 'chat.send', to: okA.body.user_id, body: { kind: 'text', text: 'private-hello' } });
const priv = await a.waitFor('chat.recv', 4000);

b.sendEnv({ type: 'sync.pull', body: { channel: '#general', after_seq: 0 } });
const chunk = await b.waitFor('sync.chunk', 4000);

const pass = rb.body.text === 'group-hello'
  && rc.body.text === 'group-hello'
  && priv.body.text === 'private-hello'
  && priv.to.startsWith('dm:')
  && chunk.body.msgs.length >= 1;

console.log(JSON.stringify({ pass, group: rb.body.text, priv: priv.body.text, privCh: priv.to, history: chunk.body.msgs.length }));
a.destroy(); b.destroy(); c.destroy();
process.exit(0);
'@ | Set-Content -Path $script -Encoding utf8

    $raw = & $nodeExe --no-warnings $script "$Port" "$lanIp" 2>&1
    $json = ($raw | Select-String -Pattern '^\{' | Select-Object -Last 1).ToString()
    Write-Host "      $json" -ForegroundColor DarkGray

    $pass = $false
    try { $pass = ($json | ConvertFrom-Json).pass } catch { }
    Record '跨 IP 群聊/私聊/补拉' $pass $(if ($pass) { '三方互通' } else { '见上方原始输出' })
} finally { Stop-Hub $hub }

# ===========================================================================
Write-Host ''
Write-Host '=== 3. 绑定隔离（只监听 127.0.0.1）===' -ForegroundColor Cyan
$hub = Start-Hub -Bind '127.0.0.1' -Tag 'bind'
Start-Sleep -Seconds 3
try {
    $r1 = Invoke-Probe -host_ '127.0.0.1' -port_ $Port -name 'B1'
    Record '绑 127.0.0.1 时本机可连' $r1.ok '应成功'

    if ($lanIp) {
        $r2 = Invoke-Probe -host_ $lanIp -port_ $Port -name 'B2'
        Record '绑 127.0.0.1 时 LAN 被拒' (-not $r2.ok) $(if ($r2.ok) { '意外连上了' } else { '正确拒绝' })
    }
} finally { Stop-Hub $hub }

# ===========================================================================
Write-Host ''
Write-Host '=== 4. UDP 广播发现 ===' -ForegroundColor Cyan
$hub = Start-Hub -Tag 'disc'
Start-Sleep -Seconds 3
try {
    $disc = Join-Path $TmpDir 'disc.mjs'
    @'
import { discoverHubs } from '../../hub/discovery.js';
const hubs = await discoverHubs({ timeoutMs: 2000 });
console.log(JSON.stringify({ count: hubs.length, hubs }));
'@ | Set-Content -Path $disc -Encoding utf8

    $raw = & $nodeExe --no-warnings $disc 2>&1
    $json = ($raw | Select-String -Pattern '^\{' | Select-Object -Last 1).ToString()
    Write-Host "      $json" -ForegroundColor DarkGray

    $count = 0
    try { $count = ($json | ConvertFrom-Json).count } catch { }
    Record 'UDP 广播发现' ($count -ge 1) "$count 台服务器应答"
} finally { Stop-Hub $hub }

# ===========================================================================
Write-Host ''
Write-Host ('═' * 62) -ForegroundColor Cyan
Write-Host '  网络测试结果' -ForegroundColor Cyan
Write-Host ('═' * 62) -ForegroundColor Cyan
$Results | Format-Table -AutoSize | Out-String | Write-Host

$failed = @($Results | Where-Object { $_.结果 -eq '失败' })
if ($failed.Count -eq 0) {
    Write-Host "全部 $($Results.Count) 项通过 ✓" -ForegroundColor Green
} else {
    Write-Host "$($failed.Count) 项失败" -ForegroundColor Red
}

# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '还需人工验证的项（本机无法模拟）:' -ForegroundColor Yellow
Write-Host '  1. 两台真实电脑：A 跑 start-hub.cmd，B 装客户端自动发现并连上'
Write-Host '  2. WiFi 客户端 ↔ 有线 Hub：确认 AP 未开启客户端隔离'
Write-Host '  3. 防火墙：首次启动时允许 Node 访问专用网络，重启后仍可连'
Write-Host '  4. 跨网段（不同 VLAN）：UDP 发现会失效，需手动填 IP，且路由须放行 TCP 8418'
Write-Host '  5. 拔掉外网（只留交换机）：确认仍能正常收发'
Write-Host ''

if ($failed.Count -eq 0) { exit 0 } else { exit 1 }
