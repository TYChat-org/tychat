# XPR 客户端插件引擎复评（修复后 · 深夜场）

> 归档说明（2026-12-18）：历史评审稿，写于拆仓前后；文中路径、行数与实现状态可能随仓库拆分和后续修复变化，最新现状以 `docs/handover-xpr.md` 与代码为准。

> 评审日期：2026-12-16（晚）
> 评审对象：`client/src/xpr/`（22 个文件、3900 行）、`client/src/core/PluginManager.*`、`client/src/core/PluginPackage.*`、`client/src/ui/` 插件集成点、`client/tools/backend.cpp` 的 RPC 模式、`shared/plugin-api.h`、`docs/plugin-api.md`、`docs/plugin-kernel-v1.md`、`docs/xprplugin-format.md`、`client/tests/`
> 代码基线：`e8bf850 fix(xpr): 按客户端评审修复状态机、资源边界、管道与逐项授权`（纳入 `d0edcc2` 的 `.xprplugin` 新格式）
> 上一轮：`docs/xpr-client-review.md`（2026-12-16 17:58，基线 `6479fe2`，**60 / 100**）

## 结论

**83 / 100（严苛口径）**

一句话：上一轮逐条点名的硬伤——握手前点停止会被自动重启、没有进程资源上限、管道只认通道不认 Ready、授权不能逐项勾选、`-32003` 缺 `data.required`、文档把未实现写成已实现、Hub 插件没接 RPC、测试翻红——这一次基本都真修了，不是改文案糊弄；内核从「边界路径上不能信」回到「可以开始信」。剩下的 17 分主要扣在三处：**v1 冻结契约还有一批明确未实现项**、**授权对话框在清单变更后默认把权限勾回去**、**新加的 `.xprplugin` 解包器缺少输入上限与大小写重叠防护**；另外 `Kernel.cpp` 反而又胖了 68 行。

## 上轮问题修复核对（13 项）

| 上轮扣分 | 状态 | 本轮证据 |
|---|---|---|
| 握手前点停止被自动重启（−6） | ✅ **已修** | `stop()` 置 `m_userStopRequested=true` 并停掉 `m_readyTimer`；`onReadyTimeout()` 只在 `Starting/Handshaking` 生效；`onFinished()` 按「用户停止→Stopped / 已 Failed→保持 / 已 Crashed→重启 / exit 0→Stopped / 其余→Crashed+重启」分流（[ProcessHost.cpp:250](../client/src/xpr/ProcessHost.cpp#L250-L279)、[:367](../client/src/xpr/ProcessHost.cpp#L367-L416)、[:445](../client/src/xpr/ProcessHost.cpp#L445-L463)） |
| 无进程级资源隔离（−5） | ✅ **基本修复** | Windows Job Object：`KILL_ON_JOB_CLOSE` + 单进程 1 GiB + 作业 2 GiB + 16 子进程上限；RPC 写入积压 >1 MiB 判 `Failed`；`host.ping` 连续 2 次无响应 → `Crashed` 并走重启/熔断（[ProcessHost.cpp:20](../client/src/xpr/ProcessHost.cpp#L20-L53)、[:297](../client/src/xpr/ProcessHost.cpp#L297-L306)、[:545](../client/src/xpr/ProcessHost.cpp#L545-L558)、[Kernel.cpp:757](../client/src/xpr/Kernel.cpp#L757-L791)） |
| 授权粒度与文档不符（−4） | ✅ **基本修复** | 确认框改为逐项复选框，`chat.sendAsUser` 默认不勾；`trustWithGrants()` 只收清单里声明过的权限；面板新增「授权管理…」「撤销信任」；确认框明确写出哪些权限「仅声明、内核无法阻止」（[PluginTrust.cpp:85](../client/src/ui/PluginTrust.cpp#L85-L152)、[Kernel.cpp:646](../client/src/xpr/Kernel.cpp#L646-L672)、[PluginManagerPanel.cpp:366](../client/src/ui/PluginManagerPanel.cpp#L366-L393)） |
| `via` 没有跨端（−3） | ⚠️ **未做，已如实标注** | 仍只在本地 `appendLocal` 角标；文档已改为「仅在客户端本地视图，跨端字段与 Hub 落库尚未实现，规划」（[plugin-api.md:198](plugin-api.md#L198)）。从「文档骗人」降级为「已知契约缺口」 |
| 管道并发 fail-open（−2） | ✅ **已修** | 并发请求进入上限 4 的 FIFO 队列，队满立即回 `busy=true` 明确拒绝；UI 不再静默吞回车——处理中与繁忙都有状态栏提示（[Pipeline.cpp:29](../client/src/xpr/Pipeline.cpp#L29-L46)、[Pipeline.h:86](../client/src/xpr/Pipeline.h#L86)、[MainWindow.cpp:1244](../client/src/ui/MainWindow.cpp#L1244-L1248)、[:1286](../client/src/ui/MainWindow.cpp#L1286-L1289)） |
| 未就绪/失联插件处理失效（−2） | ✅ **已修** | `pipelineParticipants()` 与 `invokePipelinePlugin()` 都要求 `state == Ready`；失联达阈值调用 `terminateUnresponsive()` 标 `Crashed` 后重启/熔断（[Kernel.cpp:694](../client/src/xpr/Kernel.cpp#L694-L755)、[ProcessHost.cpp:297](../client/src/xpr/ProcessHost.cpp#L297-L306)） |
| 文档/契约漂移（−8） | ✅ **大体对齐** | 事件表新增「发布状态」列（✅ 8 / ❌ 5，其中 `plugin.error` 已由 Kernel 在 `Failed/Crashed` 时发布）；管道改为 80 ms/120 ms、无熔断、FIFO 上限 4；id 规则改为 Unicode 说明；`requires.plugins` 标注只做环检测；`via` 如实标注；`-32003` 实际已带 `data.required`（[plugin-api.md:122](plugin-api.md#L122-L138)、[:37](plugin-api.md#L37)、[plugin.md:50](plugin.md#L50)、[RpcDispatcher.cpp:57](../client/src/xpr/RpcDispatcher.cpp#L57-L87)、[Kernel.cpp:485](../client/src/xpr/Kernel.cpp#L485-L494)） |
| 官方 Hub 插件未接入 XPR（−3） | ✅ **部分修复** | `plugin.json` 增加 `runtime.stdio=rpc`；`TYChat-backend.exe` 新增 RPC 模式：发 `plugin.hello`、响应 `host.ping` / `host.pipeline.invoke`（一律 pass）/ `host.shutdown`，子进程输出改写到 `settings/hub.log`；打包脚本同步（[plugin.json](../dist/TYChat-Hub-Plugin/plugin.json)、[backend.cpp:372](../client/tools/backend.cpp#L372-L380)、[:520](../client/tools/backend.cpp#L520)、[package.ps1:124](../scripts/package.ps1#L124-L127)） |
| `Kernel.cpp` 继续变胖（−2） | ⚠️ **未改善** | 812 → **880 行**（红线 600，超出 47%）；`PluginManager` 门面仍在，注释改为「历史上规划的 M5 删除未执行，当前仍是稳定门面」（[plugin-kernel-v1.md:607](plugin-kernel-v1.md#L607)、[PluginManager.h:100](../client/src/core/PluginManager.h#L100)） |
| 测试不是全绿（−2） | ✅ **已修** | 重跑 `build/client/bin/tychat-tests.exe`：**总计失败 0 项**；`[plugin]` 127、`[m4]` 30、`[m4.5]` 52、`[pluginpackage]` 41 等全部通过（限制见下节） |
| 启动入口信任不统一（−1） | ✅ **已修** | 默认「启动服务端」入口同样先 `trustInfo` → 逐项确认 → `trustWithGrants` 再 `launch`（[MainWindow.cpp:606](../client/src/ui/MainWindow.cpp#L606-L621)） |
| 握手校验宽松（−1） | ✅ **已修** | `handleHello` 只在 `Starting/Handshaking` 接受；`apiVersion` 不符 → `Failed` 不重启；`pluginId` 不符 → `Failed`；重复 hello 忽略；带 id 的请求与通知两种 hello 写法都支持并回包（[ProcessHost.cpp:465](../client/src/xpr/ProcessHost.cpp#L465-L503)、[:213](../client/src/xpr/ProcessHost.cpp#L213-L224)） |
| 小项合并（−1） | ✅ **大部修复** | EventBus 丢弃时 `qWarning`（首次及每 100 次）；config/storage key 白名单（ASCII 1–128，禁 `/`）；`host.storage.set` 改 `QSaveFile` 原子写；`restart` 改走优雅 `stop()` 等 `Stopped` 后自动 start（[EventBus.cpp:59](../client/src/xpr/EventBus.cpp#L59-L66)、[RpcDispatcher.cpp:26](../client/src/xpr/RpcDispatcher.cpp#L26-L40)、[Kernel.cpp:825](../client/src/xpr/Kernel.cpp#L825-L838)） |

## 剩余扣分（扣 17 分，总分 83）

> **后续修复核对（2026-12-21，本节为历史评审存档，以下为按当前代码核对的结果）**：
> - −4「v1 冻结契约仍有未实现项」：事件 14 个**全部已发布**（`AppReady` 粘性、`ConvOpened`、`ChatMessageAcked`、`FileUploaded`、`ThemeChanged` 等，见 protocol 事件表）；`HostPanelPull`/`HostUiAction` 已派发；`via` 已跨端落库；`requires.plugins` 已强制（启动前置+级联停用）；**管道超时计数/熔断已实现（2026-12-21：连续 3 次超时 → 熔断 30 s，到期自动恢复）**；`TYCHAT_XPR=0` 插件总开关已实现（2026-12-21）。
> - −3 解析健壮性：客户端 `PluginPackage` 已加 `payloadSize`/`archiveSize`/`fileCount` 上限、解压大小校验、大小写折叠去重、Windows 设备名校验；覆盖安装先备份 `.backups` + 停止运行中插件；已加 Ed25519 验签（`XrEd25519.cs` / `Ed25519.cpp` / xprpack `--sign/--verify`）。**仍缺仓内跨实现自动化互测**（已做手工互操作验证）。
> - −2 授权默认值陷阱：已改为内容变化时默认不勾选（`PluginTrust.cpp` `changed→default unchecked`）。
> - −2 官方 Hub 接入浅：**仍存在**（`client/tools/backend.cpp` RPC 模式忽略 `HostEvent`/`HostWelcome`、未调用 HostApi、未声明权限、默认随机邀请码只写日志）。
> - −2 Kernel 体积：已拆出 `PluginScanner`/`TrustGate`/`PipelineService`/`HealthMonitor`，但 `Kernel.cpp` 仍约 **1074 行**（> 600 红线）→ **部分缓解，仍存在**。
> - −1 Job Object 细节：`CREATE_SUSPENDED` 前置绑定 Job 已修；**仍缺 CPU 限额**（客户端 Job 只有内存/进程数上限）。

| 扣分 | 问题 | 证据 |
|---|---|---|
| **−4** | **v1 冻结契约仍有未实现项**：13 个事件中仍有 5 个从未发布（`app.ready`、`conv.opened`、`chat.message.acked`、`file.uploaded`、`theme.changed`）；`host.panel.pull` / `host.ui.action` 未实现；`via` 跨端与 Hub 落库未实现；`requires.plugins` 延迟启动未实现；管道无超时计数/熔断。文档都已标 ❌/未实现——诚实了，但「v1 已冻结」的产品仍缺近三分之一的事件面和若干能力 | [plugin-api.md:98](plugin-api.md#L98-L99)、[plugin-api.md:122](plugin-api.md#L122-L138)、[plugin-kernel-v1.md:170](plugin-kernel-v1.md#L170)、[Kernel.cpp:694](../client/src/xpr/Kernel.cpp#L694-L733) |
| **−3** | **新特性 `.xprplugin` 的解析健壮性**：头部 `archiveSize` 无上限，`qUncompress` 按声明值预分配，恶意/损坏包可让客户端尝试分配数 GB 内存；`payloadSize` 无上限，`f.read(payloadSize)` 一次性读入内存；`fileCount` 未设上限就 `entries.reserve(int(count))`；路径去重 `seen` 是大小写敏感的，Windows 下 `plugin.json` 与 `PLUGIN.JSON` 可同时进包并后写覆盖前写，导致 manifest 哈希校验通过而落盘清单是另一份；面板覆盖安装时**并没有**按格式文档第 3 节承诺先备份到 `.backups/`（成功即删旧目录），也不先停运行中的插件；v1 无签名。做得好的部分是：头部 CRC + payload SHA-256 + 清单 SHA-256、id 一致性、`/` `\` `:` `.` `..` 路径约束、文件/目录冲突检测、staging 后整体替换与失败回滚 | [PluginPackage.cpp:154](../client/src/core/PluginPackage.cpp#L154-L172)、[:199](../client/src/core/PluginPackage.cpp#L199-L227)、[:234](../client/src/core/PluginPackage.cpp#L234-L300)、[PluginManagerPanel.cpp:631](../client/src/ui/PluginManagerPanel.cpp#L631-L668)、[xprplugin-format.md:93](xprplugin-format.md#L93) |
| **−2** | **授权默认值的陷阱**：清单哈希一变（升级、改权限、被改），调用方都不传 `preselected`，确认框按「除 `chat.sendAsUser` 外全部默认勾选」预填（[PluginTrust.cpp:112](../client/src/ui/PluginTrust.cpp#L112-L114)）。此前只授予部分权限的用户升级后直接点「信任并启动」，权限会被悄悄扩大。文档却写「已信任的按原授权预勾选」——`changed()` 时 `trust.trusted()` 为 false，代码走不到按原授权预勾选的分支（[PluginManagerPanel.cpp:371](../client/src/ui/PluginManagerPanel.cpp#L371-L374)、[plugin-api.md:213](plugin-api.md#L213)） | 见左 |
| **−2** | **官方 Hub 接入仍浅**：backend RPC 模式对 `host.event` / `host.welcome` 直接忽略，没有任何 HostApi 调用或权限使用；无已保存配置时会落到默认端口 8418 + **随机邀请码**，而邀请码只出现在 `settings/hub.log` 里，首次使用的用户很难拿到；代码注释写「首次配置请在服务端菜单以控制台模式先运行一次」，但菜单与 README 都没有「控制台模式配置」入口说明 | [backend.cpp:372](../client/tools/backend.cpp#L372-L380)、[:520](../client/tools/backend.cpp#L520-L580)、[plugin.json](../dist/TYChat-Hub-Plugin/plugin.json) |
| **−2** | **`Kernel` 体积债**：`Kernel.cpp` 880 行，比上轮又多 68 行，距方案自定 600 行红线已超 47%；扫描、生命周期、事件、管道、信任、调用表仍在同一个类。门面保留已改成明示决策，不再算隐瞒，但单类过载是实打实的维护成本 | [Kernel.cpp](../client/src/xpr/Kernel.cpp)、[plugin-kernel-v1.md:607](plugin-kernel-v1.md#L607) |
| **−1** | **Job Object 细节**：`attachJob()` 在 `waitForStarted()` 之后才 `AssignProcessToJobObject`——从进程运行到加入 Job 的窗口期内它已可创建逃逸出 Job 的子进程；绑定失败只写告警继续跑（无隔离）；只有内存/进程数上限，没有 CPU 限额 | [ProcessHost.cpp:176](../client/src/xpr/ProcessHost.cpp#L176-L192)、[:308](../client/src/xpr/ProcessHost.cpp#L308-L347) |
| **−1** | **restart 与 stop 的竞态 + 回调残留**：`Kernel::restart()` 用 `m_restartAfterStop` 等 `Stopped` 后自动 start，但 `Kernel::stop()` 不清这个集合——「重启过程中再点停止」仍会在旧进程退出后被自动拉起；`RpcChannel::cancelAll()` 仍不发 `callFailed`，进程退出时 `m_calls` 里的管道/ping 条目要等该 `callId` 被复用才被覆盖 | [Kernel.cpp:497](../client/src/xpr/Kernel.cpp#L497-L544)、[:825](../client/src/xpr/Kernel.cpp#L825-L838)、[RpcChannel.cpp:96](../client/src/xpr/RpcChannel.cpp#L96-L105) |
| **−1** | **信任仍只覆盖清单文本**：`manifestHash` 只对 `plugin.json` 原始字节计算，升级只替换 exe/脚本时旧授权继续有效，不会触发重新确认 | [Manifest.cpp:235](../client/src/xpr/Manifest.cpp#L235-L237) |
| **−1** | **设计文档历史段落未同步 + 文案**：`plugin-kernel-v1.md` 仍写「用户不能逐条勾选权限」「同一时刻只允许一条消息在管道里」；「授权管理…」复用的对话框按钮仍叫「信任并启动」 | [plugin-kernel-v1.md:347](plugin-kernel-v1.md#L347)、[plugin-kernel-v1.md:532](plugin-kernel-v1.md#L532)、[PluginTrust.cpp:134](../client/src/ui/PluginTrust.cpp#L134) |

## 做得好的地方（本轮新增）

1. **修复不是改文案**：状态机、Job Object、失联判定、Ready 门控、逐项授权、`data.required`、EventBus 告警、key 白名单、QSaveFile 原子写都有对应实现和新增测试，逐条能对得上。
2. **文档诚实度大幅提升**：事件表加了「发布状态」列把 5 个未实现项直接标 ❌，`via` 明说仅本地，`requires.plugins` 明说只做环检测，id 规则改成真实实现（含 Unicode 说明），`-32003` 的 `data.required` 补上了。
3. **官方 Hub 终于走通了 RPC 链路**：`runtime.stdio=rpc` + backend 的 hello/ping/pipeline/shutdown 实现 + `package.ps1` 同步；虽然还只是最小闭环，但「内核能力对真实插件零生效」已经不成立。
4. **`.xprplugin` 格式本身设计合理**：384 字节头 + CRC + payload SHA-256 + 清单 SHA-256 + 路径约束 + 文件/目录冲突检查 + staging 后替换与失败回滚；`pluginpackage` 41 项测试通过。
5. **测试归零**：本机可运行的全部套件 0 失败（`[plugin]` 127、`[m4]` 30、`[m4.5]` 52、`[pluginpackage]` 41 等）。

## 评审范围与限制

- 本机运行 `build/client/bin/tychat-tests.exe`（18:39 构建，晚于所有源码修改）：**总计失败 0 项**。
- `[rpc]` 仍明确提示「当前环境无法创建子进程管道，已跳过 3 个进程用例」「跳过端到端测试（node 不可用）」「跳过 SDK 端到端」「跳过管道端到端」。**本轮新增的 `testStopBeforeReadyNoRestart`、`testHandshakeTimeoutStaysFailed`、`testUnresponsiveGoesToCrashed`、hello 两种写法/校验等用例都在 `canSpawnProcess()` 处提前 return，本轮未实际运行**。因此停止→重启、握手超时、失联处置、Job Object 的行为修复是源码审查 + 提交说明的结论，不是本机实测通过；请在桌面环境或 CI 复跑这些进程用例。
- 本轮新增范围：`.xprplugin` 格式与打包器（`d0edcc2`）、Hub 启动器 RPC 模式、`PluginPackage` 解包器；服务端 XPR-Server 的修复提交 `0087210` 不在本轮评分内。

## 优先修复 Top 5

1. **补齐 `.xprplugin` 输入上限与路径去重**：给 `archiveSize` / `payloadSize` / `fileCount` / 单文件 / 总解压量设上限；路径按大小写折叠（及 Windows 保留设备名）去重；覆盖安装先停运行中的插件并按文档备份到 `.backups/`；文档未写签名就说清楚「哈希只防损坏不防篡改」。
2. **授权默认最小化**：清单变化（`changed()`）时默认全不勾，或沿用上一次的 grants 预勾选；把 `plugin-api.md:213` 的描述改成与实现一致；「授权管理」对话框换掉「信任并启动」文案。
3. **补 v1 剩余契约或正式缩口**：优先补 5 个未发布事件与跨端 `via`/Hub 落库；如果短期不做，就在 `shared/plugin-api.h` 和契约版本说明里把未实现项明确标记，避免「v1 已冻结」被误读为「全部可用」。
4. **拆 Kernel**：880 行已经越过 600 红线 47%，把扫描/信任授权、管道调用表、ping 拆成独立服务类，`Kernel` 只留编排。
5. **把进程用例进回归门禁**：把 `testStopBeforeReadyNoRestart` 等移出「无管道环境自动跳过」的盲区，在能创建子进程的 CI 上强制跑；顺手修 `restart→stop` 竞态、`cancelAll` 回调清理、Job Object 在进程运行前绑定（`QProcess::setCreateProcessArgumentsModifier` 或 suspended 启动后再 Resume）。
