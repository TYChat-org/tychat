# TYChat

**内网即时聊天工具** —— 不需要外网、不需要域名、不需要在目标机安装任何运行时。

一台机器跑 Hub，其余机器装客户端，同一个局域网内即可单聊、群聊，消息落库、离线补拉、断线重连。

![消息气泡](build/tmp/bubble-preview.png)

---

## 特性

| 特性 | 说明 |
|---|---|
| 完全离线 | 不依赖公网、DNS、公网 IP，运行期零外部依赖 |
| 零配置发现 | 启动后 UDP 广播自动找到同网段 Hub，也支持手动填地址 |
| 服务端零依赖 | Node 24 内置 `net` / `dgram` / `node:sqlite`，无 `node_modules` |
| 原生客户端 | Qt 6.8 Widgets，Win10 1809+ / Win11 |
| 可靠投递 | 服务端先落库再回 ack；客户端 outbox 重连自动补发 |
| 断点补拉 | 按全局单调 `seq` 补拉，重启不丢消息 |
| 托盘常驻 | 关闭即最小化到托盘，新消息桌面通知 |
| 单文件安装 | NSIS 打包，免管理员装到 `%LOCALAPPDATA%` |

## 安装包与插件

安装包**只包含客户端**，服务端（Hub）以插件形式单独安装。

| 包 | 大小 | 内容 |
|---|---|---|
| `TYChat-Setup-0.1.0.exe` | 14 MB | 客户端 + 空的 `ExPlugin` 目录 |
| `TYChat-Hub-Setup.exe` | ~30 MB | Hub 插件安装程序（可选） |

### 插件机制

主程序启动时扫描 `<安装目录>\ExPlugin` 下的每个子目录，读取 `plugin.json` 并登记：

```
<TYChat 安装目录>\
├── tychat.exe
├── Uninstall.exe
└── ExPlugin\              ← 插件根目录（安装包自带，初始为空）
    └── hub\               ← 装 Hub 插件后出现
        ├── plugin.json
        ├── TYChat-backend.exe
        ├── node\node.exe
        └── server\*.js
```

- 有 `type: "server"` 的插件时，主程序「服务」菜单出现「启动服务端」
- 没有插件时，菜单显示「未安装服务端插件」，并提供「打开插件目录」
- 插件以**独立进程**运行，主程序退出不影响它
- 卸载插件：直接删掉 `ExPlugin\<id>` 目录

完整规范见 [docs/plugin.md](docs/plugin.md)。

### Hub 插件安装

双击 `TYChat-Hub-Setup.exe`，它会：

1. **自动查找**主程序安装目录（先读注册表，再试 `%ProgramFiles%\TYChat` 等常见路径）
2. 找不到时弹出目录选择框，手动指定含 `tychat.exe` 的文件夹
3. 校验目标目录确实是 TYChat（必须有 `tychat.exe`）
4. 把 Hub 解压到 `<主程序目录>\ExPlugin\hub\`

装完后**重启主程序**，「服务」菜单里就有「启动服务端」了。

卸载插件：再次运行安装器加 `/uninstall`，或者直接删掉 `ExPlugin\hub` 目录。

```powershell
# 静默安装到指定目录
TYChat-Hub-Setup.exe /S /DIR="C:\Program Files\TYChat"

# 静默卸载
TYChat-Hub-Setup.exe /uninstall /S
```

> 只聊天不建服务器的机器，装客户端就够了，不用装 Hub 插件。

## 快速开始# 快速开始

### 1. 安装

双击 `TYChat-Setup-0.1.0.exe`，一路下一步。

- 装到 `C:\Program Files\TYChat`（**需要管理员权限，会弹 UAC**）
- 安装时会自动把代码签名证书导入系统受信任根，装完后所有文件签名状态为「有效」
- 快捷方式建在「所有用户」的开始菜单和桌面

### 2. 在一台常开的机器上启动 Hub

开始菜单 → TYChat → **启动服务端**，或者在安装目录运行 `start-hub.cmd`。

```
========================================================
  TYChat Hub  ·  研发部
========================================================
  监听端口 : 8418
  发现端口 : 47811 (UDP)
  邀请码   : ABC123
  数据库   : tychat.db
  历史消息 : 0 条
========================================================
```

**记下邀请码**，发给同事。

### 3. 其他人装好客户端后启动

启动 TYChat → 登录面板会自动广播搜索同网段的服务器：

- 搜到了：点列表里的服务器，地址自动填好
- 没搜到：手动填 `IP:端口`（不填端口默认 8418）

填邀请码和昵称 → 连接。

### 4. 开始聊

- 左侧是会话列表（群聊 + 私聊）
- 右侧是在线成员，**点名字即可开私聊**
- `Enter` 发送，`Shift+Enter` 换行
- 关闭窗口会最小化到托盘，双击托盘图标恢复

---

## 部署形态

### 推荐：单 Hub + N 客户端

```
        ┌──────────────── 局域网（无外网）────────────────┐
        │                                                │
  [A 客户端] ──TCP──┐                        ┌──TCP── [C 客户端]
        │           │                        │           │
        │      ┌────▼────────────────────────▼────┐      │
        └─UDP─┤   Hub（一台常开机器 + 静态 IP）     ├─UDP─┘
        广播  └────────────────┬───────────────────┘
                              │
                         SQLite + 消息历史
```

选一台**有线连接、长期开机**的机器当 Hub。WiFi 环境要注意下面「故障排查」里的 AP 隔离问题。

### 换端口

```cmd
start-hub.cmd --port 9000 --invite MYCODE --name "研发部" --db D:\tychat\data.db
```

客户端登录面板填对应的端口与邀请码即可。

### 配置文件

| 位置 | 内容 |
|---|---|
| `%APPDATA%\TYChat\tychat.db` | 消息数据库（Hub 侧） |
| `%APPDATA%\TYChat\TYChat.ini` | 客户端登录偏好（服务器、端口、昵称，**不含邀请码**） |

---

## 从源码构建

### 环境要求

| 依赖 | 版本 | 说明 |
|---|---|---|
| Node.js | 24.x | 需内置 `node:sqlite`（22.5+） |
| Qt | 6.8.3 MinGW 套件 | **必须 MinGW 版**，不能与 MSVC 混编 |
| MinGW | 随 Qt 附带（GCC 13.1.0） | ABI 必须与 Qt 匹配 |
| NSIS | 3.13 | 生成安装包 |
| PowerShell | 7.x | 构建脚本 |

### 一键构建

```powershell
pwsh -NoProfile -File scripts\build-all.ps1
```

产物：

```
build/client/bin/tychat.exe          客户端
build/client/bin/tychat-tests.exe    单元与渲染测试
build/client/bin/tychat-probe.exe    连通性探测工具
dist/TYChat/                         客户端便携目录（含空 ExPlugin）
dist/TYChat-Hub-Plugin/              Hub 插件目录
dist/TYChat-Setup-0.1.0.exe          客户端安装包
dist/TYChat-Setup-0.1.0.exe          安装包
```

### 分步构建

```powershell
pwsh -File scripts\build-client.ps1            # 客户端
pwsh -File scripts\build-client.ps1 -Test      # 测试
pwsh -File scripts\build-client.ps1 -Tool      # 探测工具
pwsh -File scripts\package.ps1                 # 便携目录
makensis installer\tychat.nsi                  # 安装包
```

### ⚠️ 中文路径限制

项目位于 `D:\我的小项目\TYChat`（路径含中文）。`CMake + mingw32-make` 在此路径下**无法工作**：make 调用 `cmake.exe` 时命令行按 ANSI 代码页转码，中文路径还原失败；`moc.exe` / `windeployqt.exe` 同样会挂。

因此**唯一官方构建入口是 `scripts\` 下的 PowerShell 脚本** —— 它们把工作目录切到 `client/`，只向工具链传 ASCII 相对路径，并在 `%TEMP%` 里完成 windeployqt 部署。`client/CMakeLists.txt` 仅作参考保留。

---

## 数字签名

所有可执行文件与安装包都用 `CN=neolxsky` 的代码签名证书签名：

- 安装器启动时会自动把该证书导入「受信任的根证书颁发机构」，因此装完后的程序签名状态为**有效**
- 如果安装器本身还没被信任（首次安装），Windows 可能提示一次「未知发布者」，点「仍要运行」即可
- 也可以先以管理员身份运行 `scripts\trust-cert.ps1` 手动导入

> 这是自签名证书，不是商业 CA 签发的。Windows SmartScreen 仍可能对下载来源提示风险，这是正常现象。

## 架构

```
┌──────────────────────┐        ┌──────────────────────┐
│  tychat.exe (Qt 6)   │◄─TCP──►│  node.exe + hub.js   │
│  Widgets 原生 GUI     │  :8418  │  中转 / 落库 / 扇出   │
└──────────────────────┘        └──────────┬───────────┘
         ▲                                  │
         │ UDP :47811 广播发现                ▼
         └──────────────────────   SQLite (WAL)
```

- **传输**：TCP 上 `[uint32 大端长度][UTF-8 JSON]` 帧，单帧上限 1 MiB
- **排序**：只认服务端分配的全局单调 `seq`，不认客户端时间戳
- **去重**：只认客户端生成的 UUIDv7 `id`
- **持久化**：服务端先写库再回 `chat.ack`

完整协议见 [shared/protocol.md](shared/protocol.md)。

### 目录结构

```
TYChat/
├── shared/protocol.md          协议规范（前后端唯一契约）
├── server/                     Node 服务端（纯 JS，零 npm 依赖）
│   ├── hub.js                  连接管理、鉴权、聊天、心跳
│   ├── frame.js                帧编解码
│   ├── proto.js                信封与 UUIDv7
│   ├── store.js                SQLite 存储层
│   ├── discovery.js            UDP 广播发现
│   └── test/                   测试（74 项）
├── client/                     Qt 客户端
│   ├── src/core/               协议、网络、发现、会话模型
│   ├── src/ui/                 登录面板、主窗口、气泡委托
│   ├── tests/                  测试（86 项，含离屏渲染验证）
│   └── tools/probe.cpp         连通性探测工具
├── installer/tychat.nsi        NSIS 安装器
└── scripts/                    构建脚本
```

---

## 测试

```powershell
# 服务端
npm test

# 客户端（需要 Qt 环境）
pwsh -File scripts\build-client.ps1 -Test
$env:PATH = "D:\Qt\6.8.3\mingw_64\bin;D:\Qt\Tools\mingw1310_64\bin;" + $env:PATH
$env:QT_PLUGIN_PATH = "D:\Qt\6.8.3\mingw_64\plugins"
$env:QT_QPA_PLATFORM = "offscreen"
$env:QT_QPA_FONTDIR = "C:/Windows/Fonts"
build\client\bin\tychat-tests.exe
```

| 套件 | 项数 | 覆盖 |
|---|---|---|
| server (Node) | 88 | 帧编解码、存储、Hub 端到端、UDP 发现 |
| protocol | 56 | 帧、信封、UUIDv7、目标类型 |
| netclient | 28 | 握手、收发、重连、鉴权失败 |
| discovery | 28 | 网卡筛选、地址打分、端到端 |
| session | 50 | 排序、去重、未读、乐观发送、presence |
| render | 11 | 气泡离屏渲染（数像素验证） |

---

## 连通性排查

装好后连不上，按顺序跑：

```powershell
# 1. Hub 是否在跑？
start-hub.cmd --port 8418 --invite ABC123

# 2. 端口通不通？
Test-NetConnection 10.0.0.5 -Port 8418

# 3. 协议对不对？
build\client\bin\tychat-probe.exe --host 10.0.0.5 --port 8418 --invite ABC123 --name 排错

# 4. 发现协议通不通？（在 Hub 那台机器上看是否收到 DISCOVER）
```

`tychat-probe` 会打印完整握手过程，卡在哪一步一目了然。

---

## 故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 客户端搜不到服务器 | **WiFi AP 隔离**：很多企业/酒店 WiFi 禁止客户端互访 | 让 Hub 跑在有线的机器上；或手动填 IP |
| 客户端搜不到，但手动填 IP 能连 | 虚拟网卡抢走了广播 | 检查是否有 VMware / Hyper-V / Steam++ 的 TUN 适配器 |
| 首次启动弹防火墙提示 | Windows 在放行入站 | 勾选「专用网络」并允许 |
| 提示"邀请码错误" | 大小写不匹配 | 邀请码本身不区分大小写，检查有没有空格 |
| 一直显示"重连中" | Hub 挂了或网络中断 | Hub 恢复后客户端会自动重连（退避 1→30 秒） |
| 消息发了但对方没收到 | 不在同一频道 | 群聊需双方都在该频道；私聊点成员头像发起 |
| 安装包被杀软拦截 | MinGW 编译的 GUI 容易被启发式误判 | 加信任或从可信来源分发 |

---

## 协议要点速查

| 常量 | 值 |
|---|---|
| 协议版本 | 1 |
| 默认 TCP 端口 | 8418 |
| UDP 发现端口 | 47811 |
| 单帧上限 | 1 MiB |
| 心跳间隔 / 死链判定 | 15 s / 45 s |
| 重连退避 | 1→2→4→8→16→30 s（±20% 抖动） |
| 单条消息上限 | 8000 字符 |

---

## 开发阶段

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 协议规范、仓库骨架、构建脚手架 | ✅ |
| M1 | Node 服务端：TCP 帧、鉴权、单聊/群聊、SQLite、UDP 发现 | ✅ |
| M2 | Qt 客户端核心：协议层、网络、发现、会话模型 | ✅ |
| M3 | Qt 界面：登录、三栏布局、气泡、成员、托盘 | ✅ |
| M4 | 打包：windeployqt、NSIS 安装器、跨语言联调 | ✅ |

## License

内部使用。第三方组件：Qt 6.8（LGPLv3，动态链接）、Node.js（MIT）、NSIS（zlib/libpng）。
