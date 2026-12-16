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
| 文件传输 | 走 Hub 的独立 HTTP 端口，流式上传下载，SHA-256 校验，单文件默认上限 200 MB |
| 桌面通知 | 运行期间托盘图标显示未读数与新消息通知；关闭窗口即退出 |
| 单文件安装 | 自解压安装器（.NET Framework 自带），装到 `%ProgramFiles%\\TYChat` |

## 安装包与插件

安装包**只包含客户端**，服务端（Hub）以插件形式单独安装。

| 包 | 大小 | 内容 |
|---|---|---|
| `TYChat-Setup-0.1.0.exe` | 14.2 MB | 客户端 + `ExPlugin`（含内置 ExPluginManager） |
| `TYChat-Hub-Setup.exe` | 33 MB | Hub 插件安装程序（可选） |
| `TYChat-OfficialPlugins-Setup.exe` | 33 MB | 官方插件安装管理器：找到安装目录后一键导入内置官方插件 |

### 官方插件安装管理器

`TYChat-OfficialPlugins-Setup.exe` 内嵌了官方插件的 `.xprplugin` 单文件包，作为统一的导入入口：

1. 启动后**自动搜索** TYChat 安装目录（注册表 → 默认路径 → 正在运行的 tychat.exe），也可点「浏览…」手动选择
2. 在列表里勾选要导入的官方插件（当前内置：`hub` 服务端、`ExPluginManager` 插件管理）
3. 点「导入选中插件」→ 校验后解包到 `<安装目录>\ExPlugin\<id>\`

也可以静默使用：

```powershell
TYChat-OfficialPlugins-Setup.exe /S /DIR="C:\Program Files\TYChat"    # 导入全部官方插件
TYChat-OfficialPlugins-Setup.exe /S /uninstall /DIR="..."             # 删除可卸载的官方插件（保留内置 ExPluginManager）
```

装完**重启 TYChat** 生效。

### 导入第三方插件

管理器带一个自己的**插件库**（管理器 exe 同目录的 `PluginLibrary\`），第三方插件先导入到这里，再装到目标：

1. 点「导入 .xprplugin…」选一个第三方插件包 → 校验后解包到 `PluginLibrary\<id>\`（插件自己的目录）
2. 在列表里选中它：
   - **客户端插件**（清单 `plugin.json`）→ 点「安装到客户端」→ 复制到 `<安装目录>\ExPlugin\<id>\`
   - **服务端插件**（清单 `server-plugin.json`）→ 点「安装到服务端」→ 复制到 `<安装目录>\ExPlugin\hub\ServerExPlugin\<id>\`（需要先装好 Hub 官方插件）
3. 「从库移除」只删插件库里的那份，不影响已经安装到 TYChat 的

类型不匹配会被拦下（客户端插件不能装到服务端，反之亦然）。服务端插件的 `.xprplugin` 也用 `sdk\node\xprpack.cjs` 打包（目录里有 `server-plugin.json` 就会自动标记为服务端包）。

`.xprplugin` 的 payload 默认经过 AES-256-CBC 加密（头部 `flags` bit1），普通压缩软件无法打开；导入到 `PluginLibrary\<id>\` 时解包为明文目录（即「插件库存已解密状态」）。加密属于混淆级保护，规则见 [tychat-protocol/docs/xprplugin-format.md](third_party/tychat-protocol/docs/xprplugin-format.md)。

### .zipx 插件集合（一键导入）

多个 `.xprplugin` 可以打成一个 **`.zipx`**（标准 zip 文件，扩展名 `.zipx`）一次分发：

- **创建**：点「导出 .zipx 集合…」→ 把插件库里保留的原始 `.xprplugin` 全部打进 zip
- **导入**：点「导入 .zipx 集合…」→ 选 `.zipx`，里面所有 `*.xprplugin` 逐个校验后导入到插件库（`PluginLibrary\<id>\` 明文目录 + 原包），失败项单独列出、不中断其他包
- 集合里的每个 `.xprplugin` 仍是加密的；`.zipx` 外层是普通 zip

静默用法：

```powershell
TYChat-OfficialPlugins-Setup.exe /S /import="D:\pkgs\MyPlugin.xprplugin"                 # 只导入到插件库
TYChat-OfficialPlugins-Setup.exe /S /zipx="D:\pkgs\MyCollection.zipx"                   # 导入 .zipx 集合
TYChat-OfficialPlugins-Setup.exe /S /export="D:\pkgs\MyPlugins.zipx"                    # 把插件库导出为 .zipx 集合
TYChat-OfficialPlugins-Setup.exe /S /install=MyPlugin /target=client /DIR="C:\Program Files\TYChat"
TYChat-OfficialPlugins-Setup.exe /S /install=FileTransferServerTool /target=server /DIR="C:\Program Files\TYChat"
TYChat-OfficialPlugins-Setup.exe /S /import="D:\pkgs\MyPlugin.xprplugin" /install=MyPlugin /target=client /DIR="..."
TYChat-OfficialPlugins-Setup.exe /S /zipx="D:\pkgs\MyCollection.zipx" /install=MyPlugin /target=client /DIR="..."
```

### 插件机制

主程序启动时扫描 `<安装目录>\ExPlugin` 下的每个子目录，读取 `plugin.json` 并登记：

```
<TYChat 安装目录>\
├── tychat.exe
├── Uninstall.exe
└── ExPlugin\              ← 插件根目录（安装包自带，内含官方 ExPluginManager）
    ├── ExPluginManager\   ← 内置插件管理器（不可删除/禁用）
    │   └── plugin.json
    └── hub\               ← 装 Hub 插件后出现
        ├── plugin.json
        ├── TYChat-backend.exe
        ├── node\node.exe
        └── server\*.js
```

- 有 `type: "server"` 的插件时，主程序顶部出现独立的「服务端」菜单，含启动 / 停止 / 重启 / 运行状态
- 没有插件时，菜单显示「未安装服务端插件」，并提供「打开插件目录」
- 插件以**独立进程**运行，主程序退出不影响它
- 插件可以在 `plugin.json` 里声明菜单项（`ui.menu`）和右侧面板（`ui.panel`），主程序按声明渲染，**不执行插件代码**

### 插件管理

右侧「插件管理」页由内置插件 `ExPluginManager` 提供，支持：

| 操作 | 说明 |
|---|---|
| 列出 | 显示 id / 名称 / 版本 / 类型 / 状态 / 路径 |
| 启用 / 禁用 | 禁用即把目录改名为 `_disabled_<id>`，重启后不再加载 |
| 备份 | 复制到 `ExPlugin/.backups/<id>-<时间戳>/` |
| 还原 | 从备份列表选一个还原覆盖 |
| 打开目录 | 资源管理器直达插件根目录 |

> 插件管理页**不再提供安装与删除**：官方插件用 `TYChat-OfficialPlugins-Setup.exe` 导入；
> 第三方插件把 `.xprplugin` 解包或把插件目录放进 `ExPlugin\` 即可（也可用资源管理器直接删目录）。

打包一个 `.xprplugin`：

```powershell
node sdk\node\xprpack.cjs path\to\plugin -o dist\MyPlugin.xprplugin
```

格式规范（384 字节头部 + zlib 归档）见 [tychat-protocol/docs/xprplugin-format.md](third_party/tychat-protocol/docs/xprplugin-format.md)。

完整规范见 [docs/plugin.md](docs/plugin.md)。

### 插件开发

安装包自带 **JS 插件 SDK**（`<安装目录>/sdk/node/xpr.cjs`），复制到插件目录即可用 JS 写插件——
跑在独立进程里，**不依赖 C++ ABI 与 Qt 版本**，主程序升级不用重编译。

```js
const { connect } = require('./xpr.cjs');
const host = connect();                       // 自动握手
host.on('ChatMessageInbound', (p) => {      // 需在清单 subscriptions 声明
  if (p.message.text === '!hello') host.chat.send(p.message.conversationId, '你好');
});
```

| 文档 | 内容 |
|---|---|
| [docs/plugin-guide.md](docs/plugin-guide.md) | **从零写一个插件**（5 分钟上手、坑位、调试） |
| [tychat-protocol/docs/plugin-api.md](third_party/tychat-protocol/docs/plugin-api.md) | 运行期契约：RPC 方法 / 事件 / 权限 / 槽位（已冻结 apiVersion=1） |
| [docs/plugin.md](docs/plugin.md) | 目录结构与 `plugin.json` 字段 |
| [docs/plugin-kernel-v1.md](docs/plugin-kernel-v1.md) | 内核设计与里程碑（M0–M6） |

插件负责的事：订阅事件、调 RPC、贡献菜单与面板、在 Outbound 管道里改写或拦截消息。
**首次启用或清单变更时必须由用户确认权限**，确认后记住清单指纹。

### Hub 插件安装

双击 `TYChat-Hub-Setup.exe`，它会：

1. **自动查找**主程序安装目录（先读注册表，再试 `%ProgramFiles%\TYChat` 等常见路径）
2. 找不到时弹出目录选择框，手动指定含 `tychat.exe` 的文件夹
3. 校验目标目录确实是 TYChat（必须有 `tychat.exe`）
4. 把 Hub 解压到 `<主程序目录>\ExPlugin\hub\`

装完后**重启主程序**，顶部就会出现「服务端」菜单，点「启动服务端」即可。

卸载插件：再次运行安装器加 `/uninstall`，或者直接删掉 `ExPlugin\hub` 目录。

```powershell
# 静默安装到指定目录
TYChat-Hub-Setup.exe /S /DIR="C:\Program Files\TYChat"

# 静默卸载
TYChat-Hub-Setup.exe /uninstall /S
```

> 只聊天不建服务器的机器，装客户端就够了，不用装 Hub 插件。

## 快速开始

### 1. 安装

双击 `TYChat-Setup-0.1.0.exe`，一路下一步。

- 装到 `C:\Program Files\TYChat`（**需要管理员权限，会弹 UAC**）
- 安装时会自动把代码签名证书导入系统受信任根，装完后所有文件签名状态为「有效」
- 快捷方式建在「所有用户」的开始菜单和桌面

### 2. 在一台常开的机器上启动 Hub

打开 TYChat，点顶部 **服务端 → 启动服务端**。首次启动会弹出控制台，询问名称、端口、邀请码。

```
========================================================
  TYChat Hub  ·  研发部
========================================================
  监听地址 : 0.0.0.0:8418
  文件服务 : HTTP 8419（上限 200 MB）
  发现端口 : 47811 (UDP)
  邀请码   : ABC123
  数据库   : tychat.db
  历史消息 : 0 条
========================================================
```

**记下邀请码**，发给同事。

配置会存到 `<安装目录>\ExPlugin\hub\settings\hub.config`。**下次启动直接回车就能复用**，
想改端口/邀请码就在「直接使用这份配置启动？」时选 `n`。

数据库、配置、状态、文件实体都在这个 `settings\` 目录里——不依赖 `%APPDATA%`，
整个插件目录拷走就能迁移。

#### 服务端插件（首次启用需信任）

Hub 内置 XPR-Server 插件引擎，插件放在 Hub 安装目录的 `ServerExPlugin/`。
出于管理员信任模型，**新插件默认是「未信任」状态，不会自动启用**——内置的
`FileTransferServerTool` 文件传输服务端工具插件也一样：

1. 启动后若看到 `需要信任 : FileTransferServerTool` 或 `文件服务 : 未启用`，在 Hub 控制台执行：

   ```
   trust FileTransferServerTool
   ```

2. 重启服务端（停止 → 启动），文件服务恢复，`auth.ok` 的 `file_port` / `file_token` 正常下发。
3. `plugins` 可列出插件状态与信任状态，`untrust FileTransferServerTool` 撤销信任。

插件目录里的代码（不只是 `server-plugin.json`）都参与信任指纹；任何文件改动都需要重新 `trust`。

「服务端」菜单里还有：

| 菜单项 | 作用 |
|---|---|
| 停止服务端 / 重启服务端 | 直接控制进程，不用去任务管理器 |
| 运行状态… | 显示状态、PID、端口、邀请码和最近日志 |
| 打开数据目录 / 打开插件目录 | 资源管理器直达 |

> 菜单项会按运行状态**自动置灰**：没启动时「停止」「重启」是灰的，启动后「启动」变灰。

### 3. 其他人装好客户端后启动

启动 TYChat → **直接进入主窗口**（离线状态，标题栏和状态栏显示未连接）→
点顶部 **「连接」→「连接服务器…」**，登录面板会自动广播搜索同网段的服务器：

- 搜到了：点列表里的服务器，地址自动填好
- 没搜到：手动填 `IP:端口`（不填端口默认 8418）

填邀请码和昵称 → 连接。

> 登录框点取消**不会**退出程序，只是留在离线的主窗口，随时可以再从「连接」菜单重试；
> 想换服务器 / 换账号就再点一次「连接服务器…」（会先断开当前连接）。

### 4. 开始聊

- 左侧是会话列表（群聊 + 私聊）
- 右侧是在线成员，**点名字即可开私聊**
- `Enter` 发送，`Shift+Enter` 换行
- 关闭窗口会直接退出程序

### 5. 发文件

- 点输入框左侧的 **📎** 选文件，上传完成后消息里出现文件卡片
- 其他人在气泡上**双击**即可保存到本地
- 上传/下载都有进度，完成后校验 SHA-256
- 单文件默认上限 200 MB（Hub 启动参数 `--maxFileSize` 可调）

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

启动服务端后，在弹出控制台的交互提示里改端口、邀请码和名称即可（`TYChat-backend.exe` 不接受命令行参数，所有配置都在交互里完成）。

客户端登录面板填对应的端口与邀请码即可。

### 管理命令

服务端跑起来后，**直接在同一个控制台窗口**敲命令（`tychat>` 提示符）：

| 命令 | 作用 |
|---|---|
| `help` | 显示全部命令 |
| `status` | 运行状态：在线人数、运行时长、端口、邀请码、库路径 |
| `online` | 列出在线用户（昵称、ID、所在频道） |
| `channels` | 频道列表与成员数 |
| `invite` | 查看当前邀请码 |
| `invite new` | 重新生成邀请码（只影响新连接，已登录的同事不受影响） |
| `kick <名字>` | 踢某个用户下线（支持名字/ID 前缀） |
| `ban <IP\|名字>` | 封禁：踢下线并拒绝该 IP 再次连接 |
| `unban <IP\|名字>` | 解除封禁 |
| `bans` | 列出已封禁的 IP |
| `msg <文本>` | 以系统身份往 `#general` 发通知 |
| `msg <频道> <文本>` | 发到指定频道 |
| `stats` | 消息总数、用户数、频道数 |
| `stop` | 优雅停止服务端（等同 Ctrl+C） |

例子：

```
tychat> status
服务端    : 研发部 (srv_01a27464)
监听      : 8418（文件 8419）
运行时长  : 2 小时 13 分
在线      : 3 人 / 4 个连接
邀请码    : ABC123
数据库    : C:\Program Files\TYChat\ExPlugin\hub\settings\tychat.db

tychat> msg 服务器将在 10 分钟后维护，请保存工作
已发送到 #general（#42）：服务器将在 10 分钟后维护，请保存工作
```

> 命令只在**交互式控制台**里生效；用脚本/管道启动服务端时不会抢占 stdin。

### 配置文件

| 位置 | 内容 |
|---|---|
| `ExPlugin\hub\settings\tychat.db` | 消息数据库（Hub 侧） |
| `ExPlugin\hub\settings\files\` | 上传的文件实体 |
| `ExPlugin\hub\settings\hub.config` | 服务端配置（名称/端口/邀请码/库路径） |
| `ExPlugin\hub\settings\hub.state` | 运行状态（PID、端口、邀请码） |
| `%APPDATA%\TYChat\TYChat.ini` | 客户端登录偏好（服务器、端口、昵称，**不含邀请码**） |

> 装在 `Program Files` 时普通用户写不了程序目录，此时会自动回退到
> `%APPDATA%\TYChat`，启动时会有提示。

---

## 从源码构建

### 环境要求

| 依赖 | 版本 | 说明 |
|---|---|---|
| Node.js | 24.x | 需内置 `node:sqlite`（22.5+） |
| Qt | 6.8.3 MinGW 套件 | **必须 MinGW 版**，不能与 MSVC 混编 |
| MinGW | 随 Qt 附带（GCC 13.1.0） | ABI 必须与 Qt 匹配 |
| .NET Framework | 4.8（Win10 1809+ 自带） | 编译安装器用 `csc.exe`，运行期系统自带 |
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
build/client/bin/tychat-filetest.exe 文件传输端到端验证工具
build/client/bin/TYChat-backend.exe  Hub 启动器
dist/TYChat/                         客户端便携目录（含 ExPlugin）
dist/TYChat-Hub-Plugin/              Hub 插件目录
dist/TYChat-Setup-0.1.0.exe          客户端安装包
dist/TYChat-Hub-Setup.exe            Hub 插件安装包
```

### 分步构建

```powershell
pwsh -File scripts\build-client.ps1                       # 客户端
pwsh -File scripts\build-client.ps1 -Test                 # 测试
pwsh -File scripts\build-client.ps1 -Tool                 # 探测工具
pwsh -File scripts\build-client.ps1 -Tool -ToolName filetest  # 文件传输验证工具
pwsh -File scripts\build-client.ps1 -Backend              # Hub 启动器
pwsh -File scripts\package.ps1                            # 便携目录
pwsh -File scripts\build-installer.ps1                    # 客户端安装包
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
└──────────┬───────────┘        └──────────┬───────────┘
           │ HTTP :8419                     │
           │ 文件上传 / 下载                 ▼
           └──────────────────►  files\ + SQLite (WAL)
```

- **传输**：TCP 上 `[uint32 大端长度][UTF-8 JSON]` 帧，单帧上限 1 MiB
- **文件**：独立 HTTP 端口，`Authorization: Bearer <file_token>`，流式读写，SHA-256 校验
- **排序**：只认服务端分配的全局单调 `seq`，不认客户端时间戳
- **去重**：只认客户端生成的 UUIDv7 `id`
- **持久化**：服务端先写库再回 `chat.ack`

完整协议见 [tychat-protocol/shared/protocol.md](third_party/tychat-protocol/shared/protocol.md)。

### 目录结构

```
TYChat/
├── third_party/tychat-protocol/  协议与插件契约（git submodule：shared/protocol.md、shared/plugin-api.h、docs/）
├── server/                     Node 服务端（纯 JS，零 npm 依赖）
│   ├── hub.js                  连接管理、鉴权、聊天、心跳
│   ├── frame.js                帧编解码
│   ├── proto.js                信封与 UUIDv7
│   ├── store.js                SQLite 存储层
│   ├── kernel/                 XPR-Server 插件内核（清单/生命周期/事件/管道/信任）
│   ├── admin.js                管理控制台命令
│   ├── discovery.js            UDP 广播发现
│   └── test/                   测试（200 项）
├── ServerExPlugin/FileTransferServerTool/  服务端文件传输插件：HTTP 上传/下载（含 Range 断点续传）
├── ServerExPlugin/_sdk/        进程外插件 SDK
├── examples/ServerExPlugin/     服务端插件示例（PingPong 进程外机器人）
├── client/                     Qt 客户端
│   ├── src/core/               协议、网络、发现、会话模型、文件传输、插件扫描
│   ├── src/ui/                 登录面板、主窗口、气泡委托、插件管理面板
│   ├── tests/                  测试（227 项，含离屏渲染验证）
│   └── tools/                  probe / filetest / backend 三个工具
├── installer/csharp/           C# 自解压安装器（客户端 + Hub 插件）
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
| server (Node) | 99 | 帧编解码、存储、Hub 端到端、UDP 发现、文件服务、文件传输全链路 |
| protocol | 56 | 帧、信封、UUIDv7、目标类型 |
| netclient | 28 | 握手、收发、重连、鉴权失败 |
| discovery | 28 | 网卡筛选、地址打分、端到端 |
| session | 50 | 排序、去重、未读、乐观发送、presence |
| plugin | 32 | 插件扫描、manifest 校验、路径穿越防护 |
| fileclient | 12 | 配置、URL 构造、缺失文件、超限、未就绪 |
| render | 21 | 气泡离屏渲染（数像素验证，明暗双主题） |

---

## 连通性排查

装好后连不上，按顺序跑：

```powershell
# 1. Hub 是否在跑？
#    客户端里点「服务端 → 运行状态…」，或看任务管理器里有没有 TYChat-backend.exe

# 2. 端口通不通？
Test-NetConnection 10.0.0.5 -Port 8418

# 3. 协议对不对？
build\client\bin\tychat-probe.exe --host 10.0.0.5 --port 8418 --invite ABC123 --name 排错

# 4. 文件传输链路通不通？（连上后自动上传并下载校验）
build\client\bin\tychat-filetest.exe --host 10.0.0.5 --port 8418 --invite ABC123 --size 131072

# 5. 发现协议通不通？（在 Hub 那台机器上看是否收到 DISCOVER）
```

`tychat-probe` 会打印完整握手过程，卡在哪一步一目了然；`tychat-filetest` 会打印上传进度、服务端 SHA-256 比对和下载校验结果。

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
| M4 | 打包：windeployqt、C# 安装器、跨语言联调 | ✅ |
| M5 | 插件框架：`ExPlugin` 目录、声明式 UI 注入、内置 ExPluginManager | ✅ |
| M6 | 文件传输：HTTP 文件服务、📎 上传、双击下载、SHA-256 校验 | ✅ |

## License

本项目以 **GNU General Public License v3.0 or later（GPL-3.0-or-later）** 发布，详见 [LICENSE](LICENSE)。

第三方组件：Qt 6.8（LGPLv3，动态链接）、Node.js（MIT）。
