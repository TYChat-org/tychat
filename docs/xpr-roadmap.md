# XPR / XPR-Server 功能路线图（建议稿）

> 整理日期：2026-12-17
> 依据：[handover-xpr.md](handover-xpr.md)（§3 客户端 XPR、§4 服务端 XPR-Server、§7 已知未完成）、[plugin-api.md](../protocol/docs/plugin-api.md)、[server-plugin-kernel.md](../hub/docs/server-plugin-kernel.md)、[xpr-client-review-round3.md](xpr-client-review-round3.md)
> 性质：**建议稿**，排期与取舍待确认；不是已批准计划。
> 范围：XPR 客户端插件内核、XPR-Server 服务端插件内核、契约与插件生态（打包/安装/签名）。不含聊天业务功能。

## 0. 原则

1. **先补全已声明能力，再加新能力**：契约里已有名字、文档标了 ❌/未实现的部分优先；它们改动可控、测试好补。
2. **v1 内只做兼容新增**（新方法/事件/权限/字段），不改旧名；破坏性变更（改名、删除、改语义）等 v2 窗口一起做。签名格式、只读/交互式消息卡片、渲染装饰等已用 v1 兼容新增字段实现（2026-12-20/21），不再等 v2。
3. **契约唯一事实源是 `tychat-protocol`**：改动按 [handover-xpr.md §5.2](handover-xpr.md) 的顺序走 `protocol → client/hub → sdk/plugins → 伞仓指针`，并跑全套测试。
4. **功能越多，解析器与回归门禁越要先稳**：`.xprplugin` 输入上限、C# 安装器与 `xprpack.cjs` 互操作测试、进程 e2e 进 CI，是生态功能的入场券。

## 1. 优先级总览

| 优先级 | 功能 | 一句话价值 | 主要落点 |
|---|---|---|---|
| P0 | 客户端 Inbound 管道接入 | 收到消息也能被插件拦截/改写/打标签 | `client/src/ui/MainWindow.cpp`、`xpr/Pipeline` |
| P0 | 剩余事件 + 宿主→插件调用 | 补齐事件面与 `HostUiAction`/`HostPanelPull`，面板联动、文件/发送追踪才完整 | `MainWindow.cpp`、`xpr/Kernel.cpp`、`xpr/Manifest.cpp` |
| P0 | `via` 跨端 | 插件代发消息在所有客户端和 Hub 库中可追溯 | `protocol/shared/protocol.md`、`hub/hub.js`、`client` |
| P0 | `requires.plugins` 强制 | 依赖拓扑启动、缺失提示、停用级联，插件组合不再间歇失败 | `client/src/xpr/Kernel.cpp` |
| P0 | 服务端未发布事件 + HostApi 规划项 | 补齐服务端事件面；`sendTo`/`broadcast`/`http.route`/`ensureTable` 让插件少造轮子 | `hub/kernel/kernel.js`、`hub/hub.js` |
| P1 | 配置 schema + 自动设置页 | 插件声明配置字段，宿主自动渲染并加密敏感值 | `protocol` 清单字段、`client` 设置 UI、`hub` 配置 |
| P1 | 斜杠命令/快捷指令注册 | 输入框补全 + 统一分发，机器人插件不再手扫文本 | `protocol` 新方法/清单字段、`client` 输入框、`xpr/RpcDispatcher` |
| P1 | 插件间能力调用（客户端） | 翻译/OCR/TTS/命令路由等能力可复用；服务端已有 `provide/capability` | `protocol` 新方法、`client/src/xpr` |
| P1 | 开发者模式 | 未打包目录直载、自动重启、RPC/事件追踪、`xprpack --watch` | `client` 启动参数与 `sdk/xprpack.cjs` |
| P1 | 插件签名 + 内网插件源 + 更新回滚 | 发布者认证、局域网更新、失败回滚；解决哈希只防损坏不防篡改 | `protocol` 格式保留区、`sdk/xprpack.cjs`、`installer` C#、`client` |
| P2 | 交互式消息卡片 | 插件发带按钮/表单的消息（审批、投票、确认） | 网络协议消息 kind、`hub` 存储、`client` 渲染 |
| P2 | 消息渲染/右键动作扩展 | 插件加角标、折叠块、链接预览、右键动作 | `client` 渲染层、`protocol` 槽位/事件 |
| P2 | 服务端调度 + 审计落盘 + 诊断包 | 定时任务、审计可查、一键排障 | `hub/kernel`、`hub/admin.js`、`client` 诊断导出 |
| P2 | 进程外插件资源配额 | 服务端第三方插件内存/CPU/进程树限制 | `hub/kernel/process-host.js` |

## 2. P0：补全已声明能力

### 2.1 客户端 Inbound 管道接入
- **现状**：客户端只在 `MainWindow::sendCurrent()` 接了 `Outbound`；`Pipeline::Stage::Inbound` 没有宿主调用点。
- **做什么**：收消息落库/渲染前跑 Inbound 管道，语义与 Outbound 一致（`pass/drop/replace`，预算 120 ms）。
- **价值**：敏感词过滤、自动分类、bot 触发、消息标注不必再靠 Outbound 预判。
- **验收**：插件声明 `pipelines: [{stage:"Inbound"}]` 后能对收到的消息 drop/replace；现有 Outbound 行为与测试不回退。

### 2.2 剩余事件与宿主→插件调用
- **客户端未发布**：`AppReady`、`ConvOpened`、`ChatMessageAcked`、`FileUploaded`、`ThemeChanged`（5 个）；`HostUiAction`、`HostPanelPull` 未派发。
- **服务端未发布**：`ConnOpened`、`ConnClosed`、`ChatMessageInbound`、`FileUploaded`、`FileDeleted`（5 个）。
- **做什么**：按 `plugin-api.md` 事件表“发布状态”列逐个补发布点；同步更新发布状态与测试。`HostUiAction`/`HostPanelPull` 接到面板渲染器，先做最小闭环（按钮动作 → 宿主 → 插件请求）。
- **验收**：事件表全部 ✅；插件订阅后能收到对应事件；`HostUiAction` 有端到端用例。

### 2.3 `via` 跨端
- **现状**：只有本地 `appendLocal` 角标；网络消息不带、Hub 不落库。
- **做什么**：网络协议加 `via` 字段 → Hub 落库/广播保留 → 客户端渲染；`ChatSendAsUser` 由内核强制注入，插件不可伪造或省略。
- **验收**：A 机插件代发，B 机看到“由 XX 插件代发”；Hub 数据库有 `via` 列；伪造 `via` 的请求被忽略或拒绝。

### 2.4 `requires.plugins` 强制
- **现状**：客户端只做环检测与声明，启动时不保证依赖已就绪。
- **做什么**：按依赖拓扑启动；缺失/未启用依赖给出明确提示；停用被依赖插件时级联停用或标 `NeedsRestart`。
- **验收**：A 依赖 B 时，B 未启动 A 不进入 `Ready` 并提示原因；停 B 后 A 不再 `Ready`。

### 2.5 服务端未发布事件与 HostApi 规划项
- **做什么**：补 5 个事件；按 [server-plugin-kernel.md §11](../hub/docs/server-plugin-kernel.md) 的 🧭 项实现 `sendTo`、`broadcast`、`http.route`、`http.port`、`store.ensureTable`（`onReady/onShutdown` 已由 `ServerReady`/`ServerStopping` 事件替代，不重复做）。
- **约束**：`http.route` 要配鉴权与 `NetListen` 权限；`ensureTable` 要有 schema 白名单/命名空间限制，避免插件改坏 Store。
- **验收**：进程内/进程外插件都能调用；未授权调用被拒并记审计；`http.route` 有鉴权用例。

## 3. P1：插件开发生态

### 3.1 配置 schema + 自动设置页
- **做什么**：清单增加 `contributes.configuration`（字段类型、默认值、枚举、说明、`secret` 标记）；客户端插件面板/设置页按 schema 自动渲染表单，读写仍走 `HostConfigGet/Set`；敏感值用 Windows DPAPI 加密后再落盘。服务端提供 JSON schema 校验与配置文件模板。
- **验收**：示例插件不写 UI 即可获得可编辑设置页；`secret` 字段不进入明文日志/QSettings。

### 3.2 斜杠命令/快捷指令注册
- **做什么**：清单增加 `contributes.commands`（命令名、参数提示、权限）；客户端输入框识别 `/` 并补全，宿主统一解析后调用插件；保留管道兼容旧做法。
- **验收**：输入 `/` 出现命令列表；执行 `/ping` 能触发插件并带参数；未授权命令不展示且调用被拒。

### 3.3 插件间能力调用（客户端）
- **现状**：客户端只有清单 `capabilities` 声明与 `HostWelcome` 下发，没有注册/调用面；服务端有 `provide/capability`（进程外不支持）。
- **做什么**：新增 `HostCapability*` 方法（注册/查询/调用），带超时、重入保护与权限校验；明确“能力名全局唯一/冲突拒绝”。
- **验收**：插件 A 声明并注册能力，插件 B 授权后调用成功；停用 A 后调用失败并有明确错误码。

### 3.4 开发者模式
- **做什么**：`--plugin-dev-dir` 直接加载未打包目录（跳过 `ExPlugin` 扫描限制或并行加载）；文件监视 + 自动重启；RPC 帧/事件追踪开关（日志面板或文件）；`xprpack --watch`；Node 版宿主模拟器（不开客户端即可测插件握手/事件/管道）。
- **验收**：改插件代码保存后 1–2 秒自动重启并重新握手；追踪日志能定位一次完整 RPC 往返。

### 3.5 插件签名 + 内网插件源 + 更新回滚
- **现状**：`.xprplugin` 有 CRC/哈希与 AES 加密（内置密钥仅混淆）；哈希只防损坏不防篡改。
- **做什么**：格式保留区放 Ed25519 发布者签名（公钥指纹 + 签名）；宿主可记住“信任此发布者”；插件面板可配置局域网共享/内网 HTTP 插件源，检查更新、下载、校验、安装；覆盖安装保留上一版用于回滚。
- **约束**：格式变更要 `protocol` + `sdk/xprpack.cjs` + `installer` C# 三处联动并加互操作测试；内网源不强制 TLS，但要有签名校验兜底。
- **验收**：篡改包被拒；同发布者新版本可更新；失败可回滚到上一版；C# 与 Node 打包器互测通过。

## 4. P2：TYChat 场景差异化

### 4.1 交互式消息卡片
- 插件发送带按钮/表单的消息（审批、投票、确认、快捷回复），需要扩展网络协议消息 kind、Hub 存储与客户端渲染，并与 `HostUiAction`/`HostPanelPull` 打通双向交互。
- 风险最高、价值也高：建议等 v2 契约窗口，先做只读卡片（无按钮）验证渲染管线。
- 进度（2026-12-20）：**只读卡片（无按钮/表单）最小闭环已做**——消息 `body.card`（`{title, body, fields[{label,value}]}`）协议（plugin-api §5）；服务端插件 `host.send(channelId, text, { card })`（hub `systemMessage` 写入 body.card，process SDK 透传，sendTo/broadcast body 原样保留）；客户端 `Message::card` + `MessageModel::CardRole` + 文本卡片块渲染（`┌─`/`│`，按上限截断）；测试 hub 66/66、client `[card]` 通过。**v2 扩展（2026-12-21 补）**：交互式卡片已完成——`body.card.actions`（≤6 按钮）/`form`（≤8 字段：text/textarea/checkbox/select，required/options）、`card.plugin`（hub `host.send` 自动补发送方 id）、`HostCardAction`（客户端内核→插件）；客户端点击带交互卡片的消息弹出交互对话框（按钮 + 表单控件，必填校验），提交后调用 `Kernel::invokeCardAction`，返回 `{text}` 走普通发送、`{handled}` 无操作；delegate 卡片块显示按钮/表单提示。测试：client `test_card` + `testMessageActions`、hub `kernel-host-api`（card.plugin 自动补）。未做：卡片就地状态更新/回填结果；卡片专属配色。

### 4.2 消息渲染/右键动作扩展
- 插件给消息加角标、折叠块、链接预览，或注册消息右键动作；在 Outbound 改写之外提供结构化扩展点。
- 进度（2026-12-20）：**消息右键动作**已实现（protocol `contributes.messageActions` + `HostMessageAction`；客户端 `Manifest::messageActions`/`Kernel::messageActions()/invokeMessageAction()`、`MainWindow` 消息右键菜单、返回 `{text}` 当普通消息发送；测试 `test_plugin.cpp::testMessageActions`，客户端全量 0 失败）。角标/折叠块/链接预览等结构化渲染扩展点已补（2026-12-20）：消息 `body.decor`（badges/fold/linkPreview）协议；服务端插件 `host.send(channelId, text, card, decor)` 第四参 + SDK 透传；客户端 `Message::decor`、`MessageModel::DecorRole`、`MetaRole` 角标与 `TextRole` 折叠/预览只读文本块（按上限截断）；测试 client `test_card.cpp` + hub kernel-host-api。**专属绘制已做（2026-12-20）**：`TextRole` 保持纯文本，`MessageBubbleDelegate` 按 `CardRole`/`DecorRole` 在正文下绘制带边框圆角只读块（`extraPlainText` 与上限一致、宽度 ≤320px），`sizeHint` 随块增高；`tests/test_card.cpp` 用高度差 + 离屏 `paint` 验证。剩余的只有可点击的折叠/展开、链接点击与按钮/表单交互（等 v2 契约窗口）。

### 4.3 服务端调度 + 审计落盘 + 诊断包
- `host.schedule` 定时任务（替代插件自建 timer）；审计从 200 条内存环改为落盘/轮转 + `audit` 查询命令；客户端记录成功权限调用；一键导出诊断包（清单/哈希/日志/事件追踪/资源峰值）。
- 进度（2026-12-20）：`host.schedule` 已实现（protocol `HostSchedule`/`HostUnschedule`/`HostScheduleTick`；hub 内核进程内/进程外，每插件上限 32、intervalMs 1000..86400000、once、停用自动清理；服务端 SDK `host.schedule`/`host.unschedule`；hub 测试 16/16）。**审计落盘/轮转 + `audit` 查询命令已实现**（`<dataDir>/audit/audit.jsonl`，1 MiB/3 个历史轮转；`kernel.auditQuery(filter)`；管理控制台 `audit [N]`；测试 88/88）。客户端权限审计（AuditLog，成功/被拒的受权限调用，内存 500 条）与一键诊断包导出（store ZIP：manifest.json/audit.json/resources.json/trace.txt/logs/）已实现（client 测试 28 项）。**客户端审计已落盘**（`AppDataLocation/audit.jsonl`，1 MiB 轮转、保留 .1/.2、启动读回历史，诊断包 audit.json 含上一会话历史）；**真进程「成功权限调用→审计→诊断包」端到端已验证（2026-12-21，可 spawn 环境）**：`client/tests/test_e2e_proc.cpp` 的 `e2eaudit` 真进程插件在握手回包后调 `HostNotify` → 权限通过 → `AuditLog` 记录 ok=true → `Diagnostics::exportBundle` 导出 zip 含 `HostNotify`/`Notify`/`e2eaudit`/`manifest.json`；`[e2e-proc]` 29/0、`[rpc]` 64/0、hub 全量 221/221。

### 4.4 进程外插件资源配额
- 服务端进程外插件目前无内存/CPU/进程树限制；参照客户端 Job Object 做资源上限、超限终止与熔断。
- 进度（2026-12-20）：部分完成——服务端清单 `runtime.limits`（memoryMb 默认 1024 / maxOutputBytes 默认 32 MiB / maxLifetimeMs / maxTrips 默认 3 / tripWindowMs 默认 5 分钟 / memoryPollMs 默认 2000）；ProcessHost 输出总量+最长存活+内存轮询（Windows tasklist / Linux /proc）超限即终止进程树（Windows taskkill /T /F），limitTripped → 内核按窗口计数熔断（`isCircuitBroken` / `resetCircuit`，熔断后 activate 被拒）；测试 `hub/test/limits.test.js`（解析/清单/真进程超限→熔断；当前沙盒不能 spawn 时跳过；**2026-12-21 在可 spawn 环境实跑 3/3 通过**）。**明确不做（平台限制，见 §7）**：CPU 时间硬配额、原生 Job Object/进程数上限（hub 零 npm 依赖、纯 Node 无原生绑定）；内存轮询是软限额（主进程、不含子进程树）。

## 5. 前置技术债（不是功能，但建议先做）

| 项 | 说明 | 来源 | 当前状态（2026-12-21 核对） |
|---|---|---|
| `.xprplugin` 解析健壮性 | `archiveSize`/`payloadSize`/`fileCount`/解压总量上限；大小写折叠去重、Windows 保留设备名；客户端 `PluginPackage` 与安装器 C# 双实现同步 | 交接手册 §7.1、round3 评审 −3 | ✅ 客户端已加上限/大小写折叠/设备名校验（`test_pluginpackage.cpp` 84 项含 testInputLimits/testCaseInsensitiveDuplicate/testWindowsNameRules）；安装器 C# 与 xprpack 有独立上限；**仍缺跨实现自动化互测**（见下行） |
| 双实现互操作测试 | `xprpack.cjs` 与 `OfficialPluginsSetup.cs` 对格式/加密密钥各写一份，无自动化互测 | 交接手册 §7.2 | ⚠️ 部分：已做手工/一次性互操作验证（Node xprpack 生成的签名加密包 → C# 安装器 `/verify`、`/import=` → C++ 客户端验签/解密），**仓内自动化互测用例仍缺** |
| 客户端进程 e2e 进 CI | 真进程用例在无管道/无 node 环境会跳过；CI 必须保证跑满 | 交接手册 §7.1 | ✅ 2026-12-21：新增 `.github/workflows/ci.yml`——ubuntu Node job（契约检查 / hub 全量 / sdk / file-transfer 插件测试）+ windows client job（Qt 6.8.3 win64_mingw + MinGW 13.1.0，构建测试并运行全量含真进程 e2e）；run 50786768329 两 job 成功 |
| `Kernel.cpp` 拆分 | 约 880 行，超自定 600 行红线；把扫描/信任/管道调用表/ping 拆出 | round3 评审 −2 | ⚠️ 部分：已拆出 `PluginScanner`/`TrustGate`/`PipelineService`/`HealthMonitor`，但 `Kernel.cpp` 仍约 **1074 行**（> 600 红线） |
| 状态机小遗留 | `restart → stop` 竞态、`cancelAll` 回调残留、Job Object 在进程启动后才 attach | round3 评审 −1 | ✅ 已修（`f7f03a0`：重启竞态、取消回调、Job 前置绑定 `CREATE_SUSPENDED` → 绑定 → 恢复） |
| 信任最小化 | 清单变更后默认不勾选或沿用上次 grants；`manifestHash` 只算 `plugin.json`，只换代码不触发重新确认 | round3 评审 −2、交接手册 §7.1 | ✅ 已改为目录内容指纹（`556e99c`/`f7f03a0`）；清单/内容变化时默认不勾选授权 |
| 文档同步 | 服务端 `§8` S3 状态、`trust files` 旧 id；客户端 `plugin-kernel-v1.md` 旧段落 | 交接手册 §7.2 | ✅ 2026-12-21 已同步（本文件、handover §7、round3 评审、hub/client/sdk docs 加了修复标注与实际状态） |
| 客户端管道超时计数/熔断 | 连续超时插件应被熔断，避免反复占用管道预算 | protocol `plugin-api.md` §1.5 表、client `Pipeline.h` | ✅ 2026-12-21 已实现：`PipelineService` 连续超时 3 次 → 熔断 30 s（期间跳过、到期自动恢复；成功回包清零；`setTimeoutCircuit/isCircuitOpen/timeoutCount`）；测试 `test_circuit.cpp` |
| `TYCHAT_XPR=0` 回退开关 | 评审建议保留一个版本的无插件回退路径 | round3 评审、client docs | ✅ 2026-12-21 已实现：`PluginManager` 读 `TYCHAT_XPR=0` → `isDisabled()`，`scan/scanAsync/setDevDirs` 跳过，不加载任何插件 |
| `ChatComposerToolbar` 槽位渲染 | 协议已声明槽位但主程序未消费 | handover §7.1、协议 §3 槽位表 | ✅ 2026-12-21 已实现：`slotItems("ChatComposerToolbar")` → 输入框工具条原生按钮；点击 `invokeUiAction`（insertText 插入输入框）；服务菜单只消费 MenuServices 槽位 |
| 官方 Hub 插件接入 | RPC 模式忽略 HostEvent/HostWelcome、未调 HostApi、未声明权限、随机邀请码只写日志 | handover §7.1 | ✅ 2026-12-21：`scripts/package.ps1` 清单加 `permissions:["Notify"]`、`subscriptions:["AppReady"]`；`client/tools/backend.cpp` RPC 模式处理 `HostWelcome`、`HostEvent(AppReady)` → `HostNotify`（端口/邀请码）、`HostLog` 上报启动状态，仍回 `HostPing`/`HostPipelineInvoke`/未知 `-32601`；Python 驱动真实 exe 验证 8/8 |
| 安装器 .NET 10 exe 识别 | 新 .NET 10 安装器 exe 的 payload 在伴生 `*Setup.dll` 托管资源里，`/import` 与 GUI 识别不了 | installer/README.md | ✅ 2026-12-21：`InstallerReader` 读 apphost 内嵌 dll 名 → 同目录伴生 `*Setup.dll` 的嵌入资源（只读 PE、不执行；回退同名 `.dll`）；新增 `/probe=<文件>` 只读识别命令；实测 3/3 安装器 exe 识别正确（ExPluginManager / hub / hub+ExPluginManager）、非安装器反例 rc=1 |
| 安装器自包含单文件 | 当前框架依赖多文件（目标机需 .NET 10 Desktop Runtime） | installer/README.md | ✅ 2026-12-21：`build-installer.ps1` 切自包含单文件（`-r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true`，不启用压缩）；`InstallerReader` 支持扫描单文件内嵌托管 PE（`*Setup.dll` 元数据资源）提取 payload；实测 3 个安装器单文件（135.9 / 136.0 / 116.8 MB）与 Uninstaller（102.7 MB）构建成功，`/probe` 对单文件自身/其他单文件全部识别正确、非安装器反例 rc=1；目标机无需 .NET 10 Runtime |
| 安装器 .NET 8 识别/导入 | 需支持扫描/导入 .NET 8 构建的安装器（框架依赖多文件/单文件、自包含单文件等） | installer/README.md | ✅ 2026-12-21：用 .NET 8 SDK 8.0.428 构建的 OfficialPluginsSetup / HubSetup 安装器（框架依赖多文件、框架依赖单文件、自包含单文件、压缩单文件、ReadyToRun 单文件）`/probe` 与 `/import`（隔离插件库）全部通过；.NET 8 构建的管理器自身也能 `/probe` .NET 8 / .NET 10 安装器；同时修正旧文档：压缩单文件实测可识别 |
| 客户端 HTTP 插件源自动测试 | `PluginSource` 的 HTTP 分支未自动测（仅本地目录源 + 官方安装器 HTTP 实测） | client docs | ✅ 2026-12-21：`test_pluginsource.cpp` 本地 `QTcpServer` 模拟 HTTP 源（index / 包下载 / 404）→ `fetchIndex` / `checkUpdates` / `updateFromSource` 全过（`[pluginsource]` 61/0） |
| 主题贡献（v2 themes） | `contributes.themes` 与 `ThemeChanged` 扩展曾延期到 v2（主题写死三套） | client docs / 协议 §6.7 | ✅ 2026-12-21 已实现：清单 `theme.themes[]`（id/name/base/colors 19 字段，#rrggbb；≤8）；`Manifest::parseThemes` + `PluginInfo::themes`；`Theme` 插件主题列表/选择/持久化（`ui/themeKey`）/回退默认；`MainWindow`「主题」菜单 + `ThemeChanged` payload 增加 `theme`；测试 `testThemes` + `test_theme` |
| 折叠块/链接预览可点击 | `decor.fold` 只读文本、`linkPreview` 不可点 | protocol §5、client docs | ✅ 2026-12-21 已实现：`MessageModel` `FoldExpandedRole`/`toggleFold`（按消息 id 记忆）；delegate 按状态渲染 `▸/▾`；点击消息折叠块切换、无折叠时 `linkPreview` 打开 http/https（其它协议忽略）；优先级 卡片交互 > 折叠 > 链接 |
| 卡片就地状态更新/回填 | 已处理的动作不禁用、结果不回填 | protocol §5、client docs | ✅ 2026-12-21 已实现（本地）：`MessageModel` `CardDoneRole`/`markCardActionDone`（按消息 id 内存记忆）；点击弹窗过滤已完成动作/已提交表单；卡片块回填 `[✓ label]`/`（✓ 已提交）`；不持久化、不跨端 |
| 交互卡片发送方 | 客户端插件/普通用户不能发；`sendTo/broadcast` 需自填 `card.plugin` | protocol §5、client docs | ✅ 2026-12-21：客户端插件 `ChatSendAsUser` 可带 `card`（内核强制 `card.plugin=发送插件`）；Hub 保留 `body.card`（≤16 KiB）；`host.sendTo/broadcast` 自动补 `card.plugin`；**普通用户**输入区「卡片」按钮可发只读卡片（title + ≤3 字段，无按钮/表单）；交互卡片（按钮/表单）仍由插件发起；客户端插件发出的卡片只在装有该插件的端可交互（其它端提示插件未运行/未响应） |
| 卡片专属配色/图标 | 卡片块纯单色文本、无强调色 | client docs | ✅ 2026-12-21：`extraHtml` 主题色 HTML——标题/外框/折叠/链接用 `accent`（粗体标题）、已处理按钮与已提交表单用 `online` 绿、字段标签/描述/URL 用 `textDim`；`[card]` 50 项 + `[render]` 21 项通过；仍用 Unicode 符号（▸ ▾ ✓）无图标资源 |

## 6. 建议迭代顺序

| 迭代 | 内容 | 出口标准 |
|---|---|---|
| **R1 契约补全** | P0 五项 + 前置技术债中的解析健壮性/进程 e2e CI | 事件表全 ✅；`via` 跨端；Inbound 管道有用例；进程 e2e 不跳过；全套基线绿 |
| **R2 开发体验** | 配置 schema、命令注册、开发者模式、Kernel 拆分 | 示例插件零 UI 获得设置页；`/` 命令可用；改代码自动重启；`Kernel.cpp` 回落到红线内 |
| **R3 生态分发** | 插件签名、内网插件源、更新回滚、双实现互操作测试 | 篡改包被拒；更新/回滚可用；C# 与 Node 互测通过 |
| **R4 交互与运维** | 消息卡片、渲染/右键动作、调度/审计落盘/诊断包、服务端资源配额 | 卡片审批闭环可用；审计可查询；进程外插件超限可熔断 |

## 7. 暂缓 / 不做（v1）

- 公网插件市场：项目定位是内网/离线，先做内网源与离线导入。
- WASM/重沙箱运行时：成本高，v1 信任模型仍是“用户逐项授权 + 进程级资源上限”。
- 全量热重载（生产模式）：开发者模式只做“改代码自动重启”，生产安装仍提示重启主程序。
- 留给 v2 的：文件传输客户端**完全**外移（`FileClient` 类与双击下载仍内置；2026-12-21 已做部分外移——附件按钮优先走 `TYChatFileTransfer` 插件的 `/file` 命令，插件自己上传并 `HostFileSendAsMessage`，插件未安装/未就绪时回退内置）以及破坏性改名/删除；签名格式、消息卡片（只读+交互）、渲染装饰、主题贡献（`contributes.themes`）已用 v1 兼容新增落地，不再等 v2。
- 进程外插件 `host.provide` 实现对象：实现对象/函数无法跨进程传递且无通用代理契约——需要能力实现对象请用进程内插件（或声明能力 + 消息协议）。
- 进程外插件 `host.http.route`：路由 handler 无法跨进程传递——进程外需要 HTTP 时自行 `NetListen` 起服务（文档已给替代）。
- 服务端 CPU 时间硬配额 / 原生 Job Object / 进程数上限：hub 零 npm 依赖、纯 Node 无原生绑定；已有输出总量 / 最长存活 / 内存轮询软限额 + 超限终止 + 熔断（见 §4.4）。
