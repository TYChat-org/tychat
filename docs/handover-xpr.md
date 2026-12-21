# XPR / XPR-Server 维护交接手册

> 交接日期：2026-12-17
> 交接范围：**XPR 客户端插件内核**（`tychat-client` 仓 `src/xpr/` 及配套宿主集成）与 **XPR-Server 服务端插件内核**（`tychat-hub` 仓 `kernel/`、`ServerExPlugin/_sdk/`）
> 接任者：新的大肥鱼；交出者：原维护者（**此后转任仓库管理员**：仓库结构、submodule/版本、GitHub 组织与权限、发布脚本与 Release、README/文档归档，不再日常改代码）
> 先读：本手册 → `tychat-protocol` 的 `docs/plugin-api.md` → `tychat-client` 的 `docs/plugin-kernel-v1.md` → `tychat-hub` 的 `docs/server-plugin-kernel.md` → `tychat-plugin-sdk` 的 `docs/plugin-guide.md`

---

## 0. 一分钟速览

- 组织：**TYChat-org**（公开仓）；伞仓 `tychat` 用 submodule 固定 6 个子仓。
- **契约当前版本**：`tychat-protocol` tag `v1.0.0` + 4 个文档补丁（当前 `b417b15`，`shared/plugin-api.h` 未变）、XPR `apiVersion = 1`；`.xprplugin` 格式 v1。
- **命名已全面改为大驼峰**（`HostFileService`、`ChatMessageInbound`、`FileTransfer`…），**不保留旧名/别名**。两套契约的字符串名都是大驼峰；**JS/C++ 代码 API 成员名仍是 camelCase**（`host.chat.send`、`host.log.info`、`host.file.service`）；网络聊天协议消息类型（`chat.send`、`auth.ok`、`hello` 等）与清单 JSON 字段名（`apiVersion` 等）**不在**大驼峰范围。
- 基线（2026-12-18，伞仓根目录实测）：`check-contract` 通过；`check-fixtures` 4/4；**Hub + 集成 218/218**；**客户端 683 项 0 失败**（`TYCHAT_DIST_DIR` 指向伞仓 `dist`；无 dist 时 dist 样本跳过）；**SDK selftest 21/21**；**官方客户端插件自测 7/7**。

## 1. 仓库地图与职责边界

| 仓库（GitHub `TYChat-org/…`） | 与 XPR 相关的路径 | 说明 |
|---|---|---|
| **tychat**（伞仓） | `integration/test/`（3 个文件 19 项）、`scripts/`（发布/验收/夹具校验）、`docs/` | submodule：`protocol/ client/ hub/ sdk/ plugins/ installer/`。集成测试需要 `hub/` 与 `plugins/` 子模块 |
| **tychat-protocol** | `shared/plugin-api.h`、`docs/plugin-api.md`、`docs/file-transfer-contract.md`、`docs/xprplugin-format.md`、`scripts/check-contract.mjs` | **契约唯一事实源**；任何契约改动先改这里 |
| **tychat-client** | `src/xpr/`（22 个文件）、`src/core/PluginManager.*`、`src/core/PluginPackage.*`、`src/ui/PluginTrust.*`、`src/ui/PluginManagerPanel.*`、`src/ui/MainWindow.cpp`、`src/ui/KvPanelWidget.*`、`tools/backend.cpp`、`tests/`、`docs/plugin-kernel-v1.md` | 客户端 XPR 内核、信任 UI、插件包解析、Hub 插件（backend）RPC 模式 |
| **tychat-hub** | `kernel/`（`kernel.js` `manifest.js` `registry.js` `trust.js` `event-bus.js` `pipeline.js` `process-host.js` `index.js`）、`ServerExPlugin/_sdk/server-plugin.mjs`、`test/`、`examples/ServerExPlugin/PingPong/`、`docs/server-plugin-kernel.md` | 服务端 XPR-Server 内核、进程外插件 SDK、Hub 集成（`hub.js`、`admin.js`） |
| **tychat-plugin-sdk** | `xpr.cjs`（JS SDK，线协议常量在 `Methods`）、`xprpack.cjs`（打包器）、`selftest.cjs`、`docs/plugin.md`、`docs/plugin-guide.md`、`examples/PingPong/` | 第三方客户端插件开发入口；改动线协议常量时同步 `xpr.cjs` |
| **tychat-plugins** | `file-transfer/client/`（TYChatFileTransfer）、`file-transfer/server/`（FileTransferServerTool） | 官方插件；XPR/XPR-Server 的真实端到端使用者 |
| **tychat-installer** | `csharp/OfficialPluginsSetup.cs` 等 | 安装器；其中的 `.xprplugin` 解析/解密/`.zipx` 是**独立 C# 实现**，改格式需联动 |

边界约定：
- **你**：XPR / XPR-Server 的代码、测试、契约（与仓管协作发布）、三份内核/插件文档（`plugin-api.md`、`plugin-kernel-v1.md`、`server-plugin-kernel.md`）、`_sdk/server-plugin.mjs`、SDK 的 `xpr.cjs` 契约常量。
- **仓库管理员（原维护者）**：GitHub 组织/仓库/权限、分支保护（尚未配置）、submodule 指针与版本 tag、Release、`scripts/` 里的构建/打包/签名/验收脚本、`README`/`docs` 归档。**改仓结构、`.gitmodules`、发布、CI 设置、组织权限找仓管。**
- **联动领域（不归你日常维护，但改契约要一起改）**：官方插件业务逻辑（`tychat-plugins`）、`.xprplugin` 打包器 `xprpack.cjs` 与安装器 C# 解析器（格式/加密密钥双实现）、发布脚本。
- **评审与路线图**：近期评审稿已归档 `docs/xpr-client-review.md`、`docs/xpr-client-review-round3.md`（客户端 XPR 83/100）、`docs/xpr-server-review.md`；功能路线图建议稿 `docs/xpr-roadmap.md`（排期待确认）；更早的历史评审在 `docs/reviews/`。

## 2. 环境与常用命令

### 2.1 环境要求
- Windows 10/11 + PowerShell 7（`pwsh`；本机约定禁止 Windows PowerShell 5.1）
- Qt 6.8.3 MinGW（默认 `D:\Qt\6.8.3\mingw_64`）、配套 MinGW（`D:\Qt\Tools\mingw1310_64`）
- Node.js ≥ 22.5（本机 24.13.0；服务端用 `node:sqlite`，**零 npm 依赖**）
- Git for Windows；GitHub 操作用 `gh`（已登录账号 `God-Forge`，令牌存 keyring）。本机 hosts 把 GitHub 指向 `127.0.0.1`，需 Steam++ 在线；**WSL 内访问不了 GitHub**，联网操作走 Windows 侧
- `.NET 10` SDK（`dotnet`；仅安装器打包，安装器识别/导入兼容 .NET 8）

### 2.2 克隆（中文路径务必分步）
含中文路径时 Git Bash 的 `git clone --recursive` 会报 `.git: not a git repository`：

```powershell
git clone https://github.com/TYChat-org/tychat.git
cd tychat
git submodule update --init --recursive
```

`client/` 自己还嵌套 `third_party/tychat-protocol`，递归初始化后才能编译客户端。

### 2.3 基线测试（在伞仓根目录）

```powershell
# 契约 / 夹具一致性
node protocol\scripts\check-contract.mjs
node scripts\check-fixtures.mjs

# Hub + 跨仓集成（214 项：hub 195 + integration 19）
node --test --test-isolation=none "hub/test/*.test.js" "integration/test/*.test.js"

# SDK 自测（21 项）
node sdk\selftest.cjs

# 官方文件传输客户端插件自测（7 项）
node --test plugins\file-transfer\client\test.cjs

# 客户端测试（构建 → 运行）
pwsh -NoProfile -File client\scripts\build-client.ps1 -Test
$env:QT_PLUGIN_PATH = 'D:\Qt\6.8.3\mingw_64\plugins'
$env:QT_QPA_PLATFORM = 'offscreen'
$env:QT_QPA_FONTDIR = 'C:/Windows/Fonts'
$env:TYCHAT_DIST_DIR = (Join-Path (Get-Location) 'dist')   # 可选：复用/激活 dist 样本 24 项
client\build\client\bin\tychat-tests.exe

# 全链路验收（需先 build-all；拆仓后尚未端到端跑过，见 §8）
pwsh -NoProfile -File scripts\acceptance.ps1
```

- `build-client.ps1` 产出在 `client/build/client/bin/`。**`BUILD_BUSY`（退出码 3）** 表示并发构建锁被占，重试即可（锁文件 `client/build/.build.lock`，句柄释放）。
- 独立子仓：`tychat-hub` 里 `npm test`（195 项）；`tychat-client` 里 `pwsh -NoProfile -File scripts/build-client.ps1 -Test` 后跑 `build/client/bin/tychat-tests.exe`（无 dist 时 574 项）。
- 客户端 3 个进程端到端测试需要 `node` 可用，否则打印“跳过”；CI 必须保证 node 在 PATH。
- 修改 SDK 示例、SDK `xpr.cjs`、Hub 示例 `PingPong` 后，要同步测试夹具（`client/tests/fixtures/…`、`hub/test/fixtures/PingPong/…`），否则 `check-fixtures` 会失败。

## 3. 客户端 XPR 速查（`tychat-client`）

### 3.1 文件与职责（`src/xpr/`）
| 文件 | 职责 |
|---|---|
| `Kernel.cpp/.h` | 编排：扫描、生命周期、事件分发、管道调用、信任门面、HostPing/失联、重启/熔断。**约 880 行**（技术债，见 §7） |
| `ProcessHost.cpp/.h` | 插件子进程宿主：启动/停止状态机、`plugin.hello` 握手（`PluginHello`）、Windows Job Object 资源隔离、stdout 行缓冲上限 1 MiB、失联判定 |
| `RpcChannel.cpp/.h` | stdio NDJSON JSON-RPC 2.0 通道；`sendResult/sendError`（错误带 `data`） |
| `RpcDispatcher.cpp/.h` | 26 个方法的处理 + 权限检查 + 异步代理回包（`HostFileUpload/HostFileDownload`） |
| `EventBus.cpp/.h` | 按插件订阅过滤、异步投递；丢弃告警（首次及每 100 次） |
| `Pipeline.cpp/.h` | `Inbound`/`Outbound` 管道：按 priority 串行、`pass/drop/replace`、FIFO 队列上限 4（满回 `busy=true`）、单插件 80 ms / 总预算 120 ms、超时 pass |
| `TrustStore.cpp/.h` | 信任记录接口 + `SettingsTrustStore`（QSettings `plugins/trusted/<id>`）：清单哈希 + 逐项 grants |
| `Manifest.cpp/.h`、`ManifestValidator.cpp/.h` | `plugin.json` 解析与校验：`apiVersion`、id、权限/订阅/槽位/管道声明、路径变量展开、legacy v0 兼容 |
| `HostCallbacks.h` | 宿主业务能力回调（消息/会话/历史/通知/状态栏/**文件传输代理**） |
| `PluginLog`、`PluginState.h` | 日志与插件状态枚举 |

宿主集成：`src/core/PluginManager.*`（门面）、`src/core/PluginPackage.*`（`.xprplugin` 解析/安装）、`src/ui/PluginTrust.*`（逐项授权对话框）、`src/ui/PluginManagerPanel.*`（管理面板：启动/停止/重启/授权管理/撤销信任）、`src/ui/MainWindow.cpp`（事件发布点、`HostFile*` 回调、outbound 管道调用）、`src/ui/KvPanelWidget.*`、`tools/backend.cpp`（Hub 作为客户端插件的 RPC 模式）。

### 3.2 契约常量（`protocol` 仓 `shared/plugin-api.h`；数值/名字唯一出处）
- **方法 26 个**（`apiVersion = 1`）：
  - 插件→宿主（19）：`PluginHello`、`HostLog`、`HostNotify`、`ConvList`、`ChatHistory`、`ChatSendAsUser`、`UiStatusbarSet`、`UiPanelUpdate`、`HostConfigGet`、`HostConfigSet`、`HostStorageGet`、`HostStorageSet`、`HostStop`、`HostFileService`、`HostFilePickOpen`、`HostFilePickSave`、`HostFileSendAsMessage`、`HostFileUpload`、`HostFileDownload`
  - 宿主→插件（7）：`HostWelcome`、`HostEvent`、`HostPipelineInvoke`、`HostUiAction`、`HostPing`、`HostShutdown`、`HostPanelPull`（**`HostUiAction`/`HostPanelPull` 尚未实现派发**）
- **事件 14 个（全部已发布）**：`AppReady`（粘性：握手后补发一次）、`ConnState`、`AuthOk`、`ConvCreated`、`ConvUpdated`、`ConvOpened`、`PresenceChanged`、`ChatMessageInbound`、`ChatMessageOutbound`、`ChatMessageAcked`、`FileUploaded`、`FileProgress`、`ThemeChanged`、`PluginError`（`docs/plugin-api.md` 事件表有“发布状态”列，改动后同步更新）。
- **槽位 6 个**：`MenuServices`、`MenuTray`、`TabsRight`、`StatusbarLeft`、`StatusbarRight`、`ChatComposerToolbar`（部分槽位宿主渲染接入有限，改前先 grep 真实渲染点）。
- **权限 11 个**：`FsReadPlugin`、`FsReadAppdata`、`FsWriteAppdata`、`NetListen`、`NetConnect`、`ChatRead`、`ChatSendAsUser`、`Notify`、`ProcessSpawn`、`Clipboard`、`FileTransfer`。
- **错误码**：`-32600` 非法请求、`-32601` 方法不存在、`-32602` 参数错误、`-32001` 超时、`-32003` 权限不足（`data.required` 带权限名）、`-32004` 状态不允许、`-32005` 资源不存在。
- 管道阶段：`Inbound` / `Outbound`。

### 3.3 权限与信任（务必保持 fail-closed）
- 判定链（`RpcDispatcher::checkPermission`）：已注入 `TrustStore` → 清单哈希 == 用户确认时的哈希 → grants 含该权限；任一不满足回 `-32003` + `data.required`。
- 目前有 RPC 权限强制的方法：`HostNotify`→`Notify`；`ConvList`/`ChatHistory`→`ChatRead`；`ChatSendAsUser`→`ChatSendAsUser`；`HostStorageGet`/`Set`→`FsReadAppdata`/`FsWriteAppdata`；`HostFile*` 全部→`FileTransfer`。
- 其余声明型权限（`FsReadPlugin`、`NetListen`、`NetConnect`、`ProcessSpawn`、`Clipboard`）目前没有 RPC 强制点，只在确认框说明（`docs/plugin-api.md §4.2` 有“强制范围说明”）。
- 信任 UI：确认框逐项勾选，`ChatSendAsUser` **默认不勾选**；清单哈希变化时提示“清单与上次确认时不一致”，已信任的按原授权预勾选（评审建议最小化，未做）；「授权管理…」可逐项改授权；「撤销信任」清空记录。
- **已知边界**：客户端 `manifestHash` 只对 `plugin.json` 原始字节计算——只换 exe/脚本不改清单时不会触发重新确认（服务端指纹已改为目录内容，客户端未改）；清单哈希变化本身会导致 trust 失效需重新授权。
- `requires.plugins`：客户端只做环检测与声明，**启动时不强制依赖就绪**（服务端已按依赖拓扑排序、停用会级联）。

### 3.4 进程宿主（`ProcessHost`）
- 启动状态机：`Starting` → `Handshaking` → `Ready`；`plugin.hello` 只在 Starting/Handshaking 接受，校验 `apiVersion`/`pluginId`，重复忽略；握手超时 → `Failed`。
- 资源/健壮性：Windows Job Object（`KILL_ON_JOB_CLOSE`；单进程 1 GiB、作业 2 GiB、16 个子进程上限）；RPC 写缓冲 > 1 MiB 判失联；stdout 行上限 1 MiB；`HostPing` 连续 2 次无响应 → `terminateUnresponsive()` → `Crashed` → 重启/熔断。
- 停止：用户 `stop()` 置 `m_userStopRequested`（不自动重启）；优雅停止发 `HostShutdown` → terminate → kill；`restart()` 等 `Stopped` 后自动 start（仍有 `restart → stop` 竞态遗留）。
- 已知遗留：Job Object 在 `waitForStarted()` 之后才 `AssignProcessToJobObject`（窗口期可逃逸），绑定失败只告警继续；`cancelAll` 回调残留（见评审稿）。

### 3.5 管道（`Pipeline`）
- 客户端两条都接入了 `MainWindow.cpp`：`Inbound`（收消息落库前，`runPipeline(Stage::Inbound, message, 120, …)`）与 `Outbound`（发送前，`runPipeline(Stage::Outbound, message, 120, …)`）。
- 队列/超时行为见 §3.1；`busy` 时 UI 有状态提示，不再静默吞消息。

### 3.6 `.xprplugin` 解析（`core/PluginPackage.*`）
- 格式（`protocol/docs/xprplugin-format.md`）：384 字节头（magic、`flags` bit0=服务端包 / bit1=AES-256-CBC 加密、`payloadSha256`、`manifestSha256`、`pluginId` 等）+ zlib 归档；`.zipx` 是标准 ZIP，内含若干 `.xprplugin`（外层不加密）。
- 加密密钥内置、仅混淆级保护；**打包器 `sdk/xprpack.cjs` 与安装器 `installer/csharp/OfficialPluginsSetup.cs` 双实现**，改格式/密钥要三处联动（含 `protocol` 文档）。
- 已加固（2026-12-17，client `84fcc01` / sdk `c9c7859` / installer `0124fc9` 同步）：解析输入上限、路径大小写折叠去重与 Windows 保留名校验、覆盖备份、运行中检测等；规范见 `protocol/docs/xprplugin-format.md` §2.2/§3/§7。改这三处实现（`PluginPackage`、`xprpack.cjs`、`OfficialPluginsSetup.cs`）必须同步，且仍无自动化互操作测试。

## 4. 服务端 XPR-Server 速查（`tychat-hub`）

### 4.1 文件与职责（`kernel/`）
| 文件 | 职责 |
|---|---|
| `kernel.js` | 编排：扫描、激活/停用（含并发锁）、依赖拓扑与级联停用、事件/管道分发、信任门禁、进程宿主启动、`PROCESS_HOST_METHODS` + `PROCESS_HOST_DISPATCH`（线名→JS API 路径） |
| `manifest.js` | `server-plugin.json` 校验：`KNOWN_PERMISSIONS`（11 个）、`PIPELINE_STAGES`（`Inbound`/`Outbound`）、id 规则、默认激活超时 5000 ms |
| `registry.js` | 能力注册表：`provide(name, impl)`，同能力只允许一个提供者（冲突 → 后者失败）；`providers(name)`、`capability(name)` |
| `trust.js` | 信任记录（`ServerExPlugin/.trusted/<id>.json`）+ **目录内容指纹**（清单 + 全部非 `.` 开头文件；改代码/清单都会失效）；`trustPolicy` 三档 `enforce`（默认）/`warn`/`off` |
| `event-bus.js` | 主题订阅/异步投递；回调异常隔离；丢队列告警；插件停用自动退订 |
| `pipeline.js` | 服务端管道：`Inbound`/`Outbound`，`pass/drop/replace`，按 priority；整条默认预算 **50 ms**（比客户端 120 ms 紧） |
| `process-host.js` | 进程外宿主：stdio NDJSON JSON-RPC；stdout 行上限 1 MiB；`cwd=插件目录`；env 白名单 + `TYCHAT_PLUGIN_ID`/`TYCHAT_PLUGIN_DIR`；`HostCall` 白名单分发；退出/超时处理 |

Hub 集成：`hub.js`（`auth.ok` 下发 `file_port`/`file_token`/`max_file_size`；文件服务取 `kernel.capability('FileTransfer')`；`runPipeline('Inbound'|'Outbound', …)`；publish 事件；`shutdown` 顺序；`#projectMessage` 白名单投影）、`admin.js`（控制台 `plugins`、`trust <id>`、`untrust <id>`）。

### 4.2 清单与形态（`server-plugin.json`，apiVersion=1）
- `id`（`^[A-Za-z0-9_-]{1,64}$`）、`name`、`version`、`runtime`（`in-process` 默认；`process` 需 `entry`）、`permissions`、`subscriptions`、`contributes: { capabilities?: string[], pipelines?: [{stage, priority}] }`、`requires?: { plugins?: string[] }`。
- 进程内插件：`import` 入口并调用 `activate(host)` / `deactivate()`；能力实现对象由 `host.provide(name, impl)` 提供。
- 进程外插件：`runtime.type = "process"`，入口与 SDK `_sdk/server-plugin.mjs`；**进程插件不注册可调用实现对象**（`contributes.capabilities` 只声明）。
- 权限（`kernel/manifest.js` 的 11 个）：`NetListen`、`NetConnect`、`StorageRead`、`StorageWrite`、`ChatSend`、`AdminKick`、`AdminBan`、`ConfigRead`、`ConfigWrite`、`FileRead`、`FileWrite`（未知权限只告警不拒绝）。
- 信任：默认 `enforce`——首次启用需控制台 `trust <id>` 并重启；`trust` 记录按当前清单指纹（改文件即失效）；启动日志会列出未信任插件。
- 依赖与生命周期：`activate` 并发锁；依赖按拓扑激活，停用被依赖者时级联停用依赖者；`requires.plugins` 环检测；同名能力冲突使后者激活失败；激活超时/失败后迟到的 `provide/on/onPipeline` 等被守卫拒绝（`CONTEXT_STALE`）。
- `scan()`：存在活跃插件时拒绝，需 `stopAll()` 或 `scan({ force: true })`。

### 4.3 事件主题（服务端 v1，文档 §8）
- 已由 Hub 发布（13 个全部）：`ServerReady`、`ServerStopping`、`ConnOpened`、`ConnClosed`、`UserJoined`、`UserLeft`、`PresenceChanged`、`ChatMessageInbound`、`ChatMessageStored`、`ChatMessageBroadcast`、`FileUploaded`、`FileDeleted`、`PluginError`（`FileUploaded/FileDeleted` 在 `host.store.addFile/removeFile` 时由内核发布；`docs/server-plugin-kernel.md §8` 已同步 2026-12-17 状态）。
- 文档小债：`docs/server-plugin-kernel.md` 个别旧示例仍写 `trust files`（旧插件 id；实际官方插件 id 是 `FileTransferServerTool`），以代码为准。
- 管道预算与语义：`Inbound` 在落库前、`Outbound` 在广播前；`drop` 回错误码；仅 Active 且声明了 pipelines 的插件参与。

### 4.4 进程外插件协议（S6）
- 线方法：`Hello`（内核在 `Activate` 前发送，携带 apiVersion/pluginId/name/version/subscriptions/pipelines）、`Activate`、`Deactivate`、`Pipeline`（stage/message，2000 ms 超时）、`HostCall`（`{method, args}`）、通知 `Event`（`{topic, payload}`）。
- `HostCall` 白名单线名（18 个，`PROCESS_HOST_METHODS`）经 `PROCESS_HOST_DISPATCH` 映射到 JS 路径：
  `LogDebug/LogInfo/LogWarn/LogError`→`host.log.*`；`Info`→`host.info()`；`Send`→`host.send()`；`Capabilities`→`host.capabilities()`；`StoreGetChannel/StoreGetUser/StoreListChannels/StoreListMembers/StoreListMemberDetails/StoreListUserChannels/StoreGetFile/StoreAddFile/StoreRemoveFile`→`host.store.*`（`removeFile` 需 `StorageWrite`，删除后发布 `FileDeleted`）；`ConfigGet/ConfigSet`→`host.config.*`。
- 服务端 SDK（`ServerExPlugin/_sdk/server-plugin.mjs`）对外 JS API：`host.on/off/onPipeline/info/send/capabilities/log.*/store.*/config.*`、`host.apiVersion`。`_sdk` 与插件示例的相对路径约定是 `../_sdk/server-plugin.mjs`（部署时插件位于 `ServerExPlugin/<id>/`）。
- HostApi 已实现与规划：实现见 `docs/server-plugin-kernel.md §11`；`🧭` 规划未实现的有 `host.onReady/onShutdown`（用事件 `ServerReady`/`ServerStopping` 替代）、`host.sendTo`、`host.broadcast`、`host.store.appendMessage`/`ensureTable`、`host.http.route`/`host.http.port`。
- `host` 与激活代际（generation）绑定：超时/失败/停用后的旧 `host` 调用抛 `CONTEXT_STALE`。

### 4.5 服务端插件信任/权限与已知边界
- 进程内权限是“声明 + 审计”：`host.send` 需 `ChatSend`、`host.store.get*` 需 `StorageRead`、`addFile` 需 `StorageWrite`、`host.config.get/set` 需 `ConfigRead`/`ConfigWrite`；未授权调用被拒并记审计；审计目前是 **200 条内存环 + `audit` 事件 + 日志，未落盘**。
- 进程外插件资源配额/进程树限制**未实现**（stdout 行上限、cwd/env 白名单、hello 校验已做）。
- Hub 的官方插件（`hub` 插件，客户端 `tools/backend.cpp` RPC 模式）目前只实现最小闭环（hello/ping/pipeline pass/shutdown），**忽略 `HostEvent`/`HostWelcome`**，事件不会转给 Hub 子进程；未使用 HostApi/权限。
- 文件服务 token：`auth.ok` 下发；断线由 Hub 撤销；文件 http 服务由 `FileTransfer` 能力提供者实现（`plugins` 仓 `file-transfer/server/`）。

## 5. 契约与命名规则（改动前必读）

### 5.1 命名规则
- 契约字符串（方法、事件、权限、槽位、能力、管道阶段、服务端 `HostCall` 线名）：**大驼峰**，无旧名别名；新增同样遵循。
- 代码层 API：C++ 类/方法、JS `host.*` 语义 API（`host.chat.send`、`host.log.info`、`host.file.service()`…）保持 camelCase。
- 网络聊天协议消息类型（`chat.send`/`recv`/`ack`、`auth.ok`、`hello`、`pong`、`sync.*`…）与清单 JSON 字段名不变。
- 服务端 `HostCall` 的线名（`LogInfo`、`StoreGetChannel`…）与 JS 路径（`host.log.info`、`host.store.getChannel`）由 `PROCESS_HOST_DISPATCH` 映射——新增 HostApi 方法时三处同步：`PROCESS_HOST_METHODS`、`PROCESS_HOST_DISPATCH`、`_sdk/server-plugin.mjs`。

### 5.2 契约变更清单（建议按顺序）
1. **`tychat-protocol`**：改 `shared/plugin-api.h`（常量值/新增常量）与 `docs/plugin-api.md`（方法/事件/权限/槽位表 + 事件“发布状态”列）；涉及文件传输改 `docs/file-transfer-contract.md`；涉及插件包改 `docs/xprplugin-format.md`。`node scripts/check-contract.mjs` 只校验“方法名在文档出现”，**事件/权限/槽位/SDK 常量没有自动校验**，需人工逐项同步（可顺手增强该脚本）。破坏性变更要递增 `apiVersion` 并在 `docs/plugin-api.md` 注明（当前冻结 v1，尚无 v2 计划）。
2. **`tychat-client`**：`RpcDispatcher`（新增方法/权限检查/参数校验）、`Kernel`/`Manifest`/`Pipeline`（事件/槽位/阶段）、`ManifestValidator`、`PluginTrust`（权限文案/默认勾选）、`MainWindow`（发布点/回调/槽位渲染）；测试同步（`test_m2` 方法表/权限、`test_trust` 权限名与 label、`test_rpc` 端到端脚本、`test_plugin`/`test_pluginmenu`/`test_pluginpackage`、`test_m4` 管道）。客户端 fixtures 在同仓 `tests/fixtures/`（`pingpong/main.cjs`、`sdk/xpr.cjs`）。
3. **`tychat-hub`**：`kernel.js`（方法分发/事件/管道/白名单映射）、`manifest.js`（权限枚举/阶段）、`hub.js`（发布点/runPipeline/能力集成）、`admin.js`（如需新命令）；测试 `test/kernel*.test.js` 同步（共有 `kernel.test.js`、`kernel-s4`、`kernel-lifecycle`、`kernel-host-api`、`kernel-event-pipeline`、`kernel-bot`、`kernel-process`、`kernel-review-fixes`、`kernel-files-plugin` 已迁至伞仓 integration、`files`/`e2e-file`/`kernel-plugin` 在伞仓 integration）。
4. **`tychat-plugin-sdk`**：`xpr.cjs` 的 `Methods` 表与文档链接；`selftest.cjs`；`docs/plugin.md`、`docs/plugin-guide.md`；`examples/PingPong/`。
5. **`tychat-plugins`**：官方两端插件按其契约实现（`FileTransfer`/`HostFile*`）；客户端 README 权限名等。
6. **`tychat`（伞仓）**：在 `git add <submodule>` 更新各子模块指针；跑 §2 全套；同步 `scripts/check-fixtures.mjs` 的源/夹具对应关系（夹具在伞仓 `client/tests/fixtures/…` 与 `hub/test/fixtures/PingPong/…`，源在 `sdk/…` 与 `hub/examples/…`）。
7. 通过后通知**仓库管理员**打 tag/发布（`tychat-protocol` 先打 tag，如 `v1.x.0`；子仓按需 tag；伞仓更新指针后发布）。

### 5.3 提交与协作
- Conventional Commits 风格、中文摘要（如 `feat(xpr): …`、`fix(xpr-server): …`、`refactor(plugin-api): …`、`docs: …`）。
- 每个子仓各自提交推送；伞仓只收 submodule 指针 + 集成测试/文档/脚本。
- 不要把无关文件混入提交；`docs/` 下的评审稿/路线图/交接手册由仓管归档维护。
- 需要 GitHub 写权限/建仓/改组织设置 → 找仓管；推送前核对 `git remote -v`（本地 clone 派生的临时仓 origin 常指向本地源仓，曾发生过 `gh repo create --push` 不设 origin 导致 tag 误推本地主仓的事故）。

## 6. 关键文档入口
| 文档 | 位置 |
|---|---|
| 客户端插件契约（RPC/事件/权限/槽位/错误码/发布状态） | `protocol/docs/plugin-api.md`（<https://github.com/TYChat-org/tychat-protocol/blob/main/docs/plugin-api.md>） |
| 网络协议 | `protocol/shared/protocol.md` |
| 文件传输契约 | `protocol/docs/file-transfer-contract.md` |
| `.xprplugin` / `.zipx` 格式 | `protocol/docs/xprplugin-format.md` |
| 客户端内核设计与里程碑（含历史未做项） | `client/docs/plugin-kernel-v1.md` |
| 服务端内核设计与里程碑（§11 HostApi、§17 进程外、§18 评审修复） | `hub/docs/server-plugin-kernel.md` |
| 插件开发指南 / 清单规范 | `sdk/docs/plugin-guide.md` / `sdk/docs/plugin.md` |
| SDK API 与 xprpack 用法 | `sdk/README.md` |
| 官方文件传输插件 | `plugins/README.md`、`plugins/file-transfer/{client,server}/` |
| 部署与运维 | `docs/deployment.md` |
| 历史评审归档 | `docs/reviews/plugin-kernel-review*.md` |
| 近期评审稿（已归档） | `docs/xpr-client-review-round3.md`（83/100）、`docs/xpr-client-review.md`、`docs/xpr-server-review.md` |
| 功能路线图（建议稿） | `docs/xpr-roadmap.md` |

## 7. 已知未完成与评审遗留（排期参考）

> **2026-12-21 状态更新（按当前代码核对；下文为 2026-12-17/18 的历史记录，是否已修以本条为准）**：
> - §7.1 已修：`HostUiAction`/`HostPanelPull` 已派发；`via` 已跨端（Hub 落库+回显）；`requires.plugins` 已强制（启动前置检查+级联停用）；`manifestHash` 已改目录内容指纹（内容变更默认不重新授予权限）；`restart→stop` 竞态 / `cancelAll` 回调 / Job Object 前置绑定已修（`f7f03a0`）；`Kernel.cpp` 已拆出 `PluginScanner`/`TrustGate`/`PipelineService`/`HealthMonitor`，但**仍约 1074 行（超 600 红线）→ 仍存在**；14 个事件已全部发布、`.xprplugin` 解析已加上限/大小写/设备名校验、已有签名+加密+双端验签。
> - §7.1 仍存在：客户端真进程 e2e 已在可 spawn 环境跑满（2026-12-21：`[rpc]` 64/0、`[e2e-proc]` 29/0，含权限审计→诊断包端到端；hub 全量 221/221）；受限沙盒自动跳过；**CI 已加（`.github/workflows/ci.yml`：ubuntu Node job + windows Qt 客户端 job，run 50786768329 两 job 成功）**；官方 Hub 插件（`TYChat-backend`）接入已补（2026-12-21：清单 `permissions:[Notify]` + `subscriptions:[AppReady]`；RPC 模式处理 `HostWelcome`、收到 `HostEvent(AppReady)` 后 `HostNotify` 通知端口/邀请码、`HostLog` 上报启动状态；stdio 驱动真实 exe 验证 8/8）；槽位渲染已补齐（`ChatComposerToolbar` 已实现：2026-12-21）；`TYCHAT_XPR=0` 总开关已实现（2026-12-21：禁用全部插件，旧 v1 直连路径已不存在）；`dist` 样本测试依赖 `TYCHAT_DIST_DIR`。
> - §7.2 已修：越权审计已落盘/轮转 + `audit` 命令（`kernel/audit-log.js`）；`host.sendTo`/`broadcast`/`store.appendMessage`/`ensureTable`/`http.route/port/token` 已实现；进程外资源边界已做**部分**（`runtime.limits`：输出总量/最长存活/内存轮询 → 超限终止+熔断；**仍缺** CPU 硬配额、原生 Job Object/进程数上限、macOS 内存轮询）；`provide` 进程外仍不支持（设计限制）；`trust files` 旧 id 已改 `FileTransferServerTool`。
> - §7.2 仍存在：事件未转发到 Hub 插件子进程（backend 忽略 `HostEvent`）；安装器 C# 与 xprpack 无自动化互测（手工验证已做）。
> - §7.3 仍存在：**子仓各自** CI/分支保护未配置（伞仓 CI 已于 2026-12-21 加上并通过）；`build-all.ps1` 等发布链未端到端跑通（.NET 10 迁移后 `build-installer.ps1` 各模式已本地跑通，完整 build-all 未跑）。

### 7.1 客户端 XPR
> 2026-12-17 维护者已补齐：14 个事件全部发布（`AppReady` 粘性）、`Inbound` 管道接入、`.xprplugin` 解析加固。以下为剩余项。
- **`HostUiAction`、`HostPanelPull` 尚未实现派发**（方法已在契约表里声明）。
- **`via` 不跨端**：仅本地 `appendLocal` 角标；协议无 `via` 字段、Hub 不落库（文档已如实标注）。
- **`requires.plugins` 不强制**：客户端只做环检测，不按依赖顺序启动。
- **`manifestHash` 只算 `plugin.json` 文本**：只换代码不触发重新确认；信任 UI 在清单变化时按旧授权预勾选（评审建议最小化）。
- **`Kernel.cpp` 约 885 行**（自定 600 行红线，未拆分）。
- **`restart → stop` 竞态**、`cancelAll` 回调残留、Job Object 在进程启动后才 attach（见评审稿 Top 5）。
- **`.xprplugin` 三处实现同步**：解析/打包/安装器 C# 的格式与上限规则已同步加固，但仍无自动化互操作测试（见 §7.2 末条）。
- **客户端测试盲区**：3 个进程 e2e 在无 node/无管道环境会跳过；CI 要保证跑满；dist 样本（24 项断言）依赖 `TYCHAT_DIST_DIR`/`dist` 产物。
- **官方 Hub 插件接入浅**：backend RPC 模式忽略 `HostEvent`/`HostWelcome`，未调用 HostApi、未声明权限；无已保存配置时默认 8418 + 随机邀请码。
- 槽位部分未接渲染（如 `ChatComposerToolbar`）；改 UI 槽位前先 grep 渲染点。

### 7.2 服务端 XPR-Server
- **审计落盘**：✅ 已实现（2026-12-20：`<dataDir>/audit/audit.jsonl` 轮转 + `audit` 命令；历史原文：「当前 200 条内存环 + `audit` 事件 + 日志；评审建议落盘」）。
- **进程外插件资源边界**：无资源配额/进程树限制；`_sdk` 进程插件只声明能力、不注册实现（`provide` 在进程插件中不可用）；越权与权限在进程内是声明+审计。
- **HostApi 规划**：✅ 大部分已实现——`host.sendTo`/`broadcast`/`store.appendMessage`/`ensureTable`/`http.route/port/token`；`onReady/onShutdown` 仍用 `ServerReady`/`ServerStopping` 事件替代。
- **事件未转发到 Hub 插件子进程**（backend 忽略 `HostEvent`）→ ⚠️ **仍存在**；`via` 已落库（2026-12-19 已实现）。
- 服务端文档有旧名残留：`trust files` 示例中的 `files` 旧 id 应为 `FileTransferServerTool`（改名后未全面更新）；`§13` 仍称 files。
- 安装器 C# 与 SDK `xprpack.cjs` 对 `.xprplugin`/加密密钥是双实现，无自动化互操作测试（格式变更必须两边同步并人工/CI 验证）。

### 7.3 待仓管处理（非代码）
- 子仓 CI 与分支保护未配置；拆仓后 `scripts/build-all.ps1` / `package.ps1` / `build-installer.ps1` / `acceptance.ps1` **仅做了路径适配与语法检查，尚未端到端跑通发布链**（需 Windows + Qt windeployqt + csc + 签名证书）。评审稿/路线图已归档、伞仓历史 tag 已推送；`client` 内嵌套协议指针已同步到 `b417b15`。

## 8. 环境陷阱与故障排除

1. **中文路径 Git Bash**：`git clone --recursive` 报 `.git: not a git repository` → 分步 clone + `git submodule update --init --recursive`；`git filter-branch` 在中文路径直接失败 → 需在 WSL 的 git 对 `/mnt/d/…` 运行并加 `-c safe.directory='*'`（但 WSL 访问不了 GitHub，网络在 Windows 侧）。
2. **GitHub 网络**：hosts 把 GitHub 指向 `127.0.0.1`，需 Steam++ 运行；`gh auth status` 确认已登录（当前账号 God-Forge）；push 前必须 `git remote -v` 确认指向目标 GitHub 仓，**不要对 origin 指向本地源仓的临时 clone 执行 `gh repo create --push`**（会推错）。
3. **构建锁**：`client/build/.build.lock` 被占时脚本输出 `BUILD_BUSY` 并退出 3 → 稍后重试；不要删锁文件（句柄随进程释放）。
4. **Qt 测试环境变量**：`QT_PLUGIN_PATH`（Qt `plugins` 目录）、`QT_QPA_PLATFORM=offscreen`、`QT_QPA_FONTDIR=C:/Windows/Fonts` 缺一可能失败。
5. **Node 24 的 `fs.cpSync`**：本机对目录递归会崩溃（`0xC0000409`）→ 用 `readdirSync` + `copyFileSync` 手写递归（`hub/test/kernel-process.test.js` 的 `copyDirSync` 即为此）；新测试不要用 `cpSync`。
6. **测试临时目录**：依赖 `build/tmp` 的测试要自己 `mkdirSync(base, { recursive: true })`（伞仓/新克隆没有 build 目录）；`admin.test.js` 的封禁持久化测试已这样修过。
7. **等待子进程消息的测试**：别写只在收到数据时才检查 deadline 的 `waitFor`（会永久挂起）；要加真正的 `setTimeout` 超时。
8. **文件删除**：服务端曾遇到 `rmSync(file, { force: true })` 不删文件的情况，TrustStore 撤销已改 `unlinkSync`；新增删除逻辑注意验证。
9. **服务端信任**：测试用 `trustPolicy: 'off'`；真实启动默认 `enforce`，改插件文件（不只是清单）会令信任失效（指纹覆盖目录内容）；改插件后需重新 `trust <id>`。
10. **行尾/编码**：仓库文件多数为 CRLF；批量脚本读写保持原行尾（Python 用二进制或 `newline=''`），避免整文件 diff。
11. **构建耗时/机器休眠**：本机休眠会挂起编译进程（曾出现 21 小时后继续）；重跑前先确认没有残留构建进程与锁。
12. **测试夹具漂移**：`client/tests/fixtures/{pingpong/main.cjs, sdk/xpr.cjs}` 与 `hub/test/fixtures/PingPong/*` 是副本；改源（`sdk/examples/PingPong`、`sdk/xpr.cjs`、`hub/examples/ServerExPlugin/PingPong`）后同步副本并跑 `node scripts/check-fixtures.mjs`。
13. **命名替换误伤**：全局文本替换会把 JS API（`host.log.info`、`host.chat.history`）也改成大驼峰（曾把 `HostLog` 打进示例导致 `HostLog is not defined`）。契约改名只改字符串常量/文档，保留 JS API 的 camelCase；改完必须跑示例/自测。
14. **后台/长命令**：用可回收的后台 job，记下 id；结束前收集输出或 kill。别用 `| head` 管道去截构建脚本（会 SIGPIPE、旧版可能留僵尸锁）。

## 9. 第一次上手清单

1. 伞仓分步 clone + `git submodule update --init --recursive`（见 §2.2）。
2. 按 §2.3 跑基线：218 / 683（带 `TYCHAT_DIST_DIR=dist`；无 dist 时跳过 dist 样本）/ 21 / 7，记录结果确认环境正常。
3. 通读 `protocol/docs/plugin-api.md`、`client/docs/plugin-kernel-v1.md`、`hub/docs/server-plugin-kernel.md`。
4. 读 `docs/xpr-client-review-round3.md`（最近评审、83/100）与 `docs/xpr-server-review.md`，对照 §7 了解遗留；路线图见 `docs/xpr-roadmap.md`。
5. 先做一个小练习：例如补一个已声明但未发布的事件（`ThemeChanged`/`FileUploaded` 等）——按 §5.2 的清单走一遍 `protocol → client/hub → sdk/插件/夹具 → 伞仓指针`，确认测试全绿。
6. 记住边界：契约先 protocol；命名大驼峰；不兼容旧名；JS API 保持 camelCase。
7. 分支/提交：子仓提交并 push（需要权限找仓管），提交信息中文 Conventional Commits；伞仓更新 submodule 指针。
8. 改契约/发布/仓库结构前通知仓管；不要动 `.gitmodules`、发布脚本与组织设置。
9. 运行测试/CI 时确保 node 在 PATH、Qt 环境变量齐全、不跳过关键 e2e。
10. 发布前与仓管一起跑 `scripts/build-all.ps1` / `acceptance.ps1`，确认发布链（拆仓后尚未端到端验证）。

## 10. 与仓库管理员（原维护者）的协作分工

- **仓库管理员**：TYChat-org 组织与仓库、分支保护、权限；submodule 指针与版本 tag；Release 与签名；`.gitmodules`、`scripts/` 发布链；`README`、`docs/` 归档；CI；仓库卫生；许可证。
- **XPR / XPR-Server 维护者（你）**：`tychat-client/src/xpr/` 及插件宿主集成、`tychat-hub/kernel/` + `ServerExPlugin/_sdk/`、SDK `xpr.cjs` 契约常量、三份内核/插件文档、`protocol` 契约（与仓管协作打 tag）、相关测试。
- **需要联动**：官方插件功能（plugins 仓）、`.xprplugin` 打包器/安装器（sdk/installer 仓）、发布脚本；需要改跨仓结构或发布时找仓管。
- 本机 `build/` 下拆分/验证临时目录（忽略，不提交）；伞仓 `docs/` 下评审稿与路线图均已归档入库。

> 祝新鱼接手顺利；契约是骨头，测试是鳃，别让它们漏水。
