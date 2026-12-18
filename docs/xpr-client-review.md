# XPR 客户端插件引擎评审（当前基线）

> 归档说明（2026-12-18）：历史评审稿，写于拆仓前后；文中路径、行数与实现状态可能随仓库拆分和后续修复变化，最新现状以 `docs/handover-xpr.md` 与代码为准。

> 评审日期：2026-12-16
> 评审对象：`client/src/xpr/`（22 个文件、3507 行）、`client/src/core/PluginManager.*`（门面）、`client/src/ui/` 中的插件集成点（`MainWindow.cpp`、`PluginManagerPanel.cpp`、`PluginTrust.cpp`）、`shared/plugin-api.h`、`docs/plugin-api.md`、`docs/plugin-kernel-v1.md` 与 `client/tests/`
> 代码基线：`6479fe2 feat(ui): 启动直接进主窗口，稍后再连接服务器`
> 上一轮：`docs/plugin-kernel-review-round2.md`（2026-12-14，68 / 100）

## 结论

**60 / 100（严苛口径）**

一句话：第二轮最重的「权限形同虚设」确实补上了——`RpcDispatcher` 现在是 fail-closed 的哈希 + 授权双查，这是实打实的加分；但这一轮翻出了上一轮没发现的状态机硬伤（启动后没握手就点停止，插件会被自动重启回来），以及一批「文档写成已约定、实现没有」的契约落差（逐项授权、跨端 via、6 个事件、16 ms 管道、依赖延迟启动、`data.required`）。另外资源隔离这个第二轮就点名的 P1 依然为零。骨架仍是好骨架，但离「能把第三方插件丢进去」还差一层可靠性。

> 相较第二轮（68）：权限强制 +8、崩溃链路用例 +1、中文路径提示 +1、本地 via 标记 +1；但新发现的状态机漏洞、契约漂移与测试翻红，扣回 −19，净 −8。

## 扣分明细（扣 40 分）

### 严重问题（共扣 22 分）

| 扣分 | 问题 | 证据 |
|---|---|---|
| **−6** | **在握手完成前点「停止」，插件会被自动重启回来**。`stop()` 不停止 `m_readyTimer`；`onReadyTimeout()` 不检查当前状态，RPC 插件被从 `Stopping` 覆写成 `Failed` 并 `killNow()`，Legacy 插件被从 `Stopping` 覆写成 `Legacy`。随后 `onFinished()` 用 `m_state == Stopping` 判定是否用户主动停止，此时已被覆写，于是走 `Crashed` → `scheduleRestart()`。触发条件：启动后、`readyTimeoutMs`（默认 5 s）到期前点停止。第二个连带问题是 `onReadyTimeout` 对 RPC 插件标注的 `Failed("握手超时")` 会被 `onFinished` 立即改写成 `Crashed` 并进入自动重启，直到熔断计数耗尽 | [ProcessHost.cpp:186](../client/src/xpr/ProcessHost.cpp#L186-L208)、[ProcessHost.cpp:226](../client/src/xpr/ProcessHost.cpp#L226-L258)、[ProcessHost.cpp:286](../client/src/xpr/ProcessHost.cpp#L286-L300)、[ProcessHost.cpp:182](../client/src/xpr/ProcessHost.cpp#L182) |
| **−5** | **进程级资源隔离仍是零（第二轮 P1 未做）**。全仓库没有 `CreateJobObject` / `JOBOBJECT_*` / 内存配额 / CPU 配额，`ProcessHost` 只是裸 `QProcess`。插件 `while(true){}` 或内存炸弹仍可拖死整机；主程序被强杀/崩溃时子进程没有 Job Object 兜底，会留孤儿；RPC 模式向挂死插件持续发 ping/管道请求，QProcess 写缓冲没有上限 | [ProcessHost.cpp:90](../client/src/xpr/ProcessHost.cpp#L90-L124)、[ProcessHost.cpp:345](../client/src/xpr/ProcessHost.cpp#L345-L350)；全仓 `grep CreateJobObject` 无结果 |
| **−4** | **授权粒度与权限覆盖和文档对不上**。① 确认框只有「信任并启动 / 取消」一个按钮（[PluginTrust.cpp:90](../client/src/ui/PluginTrust.cpp#L90-L95)），`Kernel::trust()` 直接把清单声明的**全部**权限写入 grants（[Kernel.cpp:614](../client/src/xpr/Kernel.cpp#L614-L629)），没有文档 §4.2 说的「`chat.sendAsUser` 默认不授予、用户必须逐项显式勾选」；② `revokeTrust` 只有核心 API，UI 无任何撤销/修改授权的入口；③ 权限表里的 `fs.read:plugin` / `net.listen` / `net.connect` / `process.spawn` / `clipboard` 在进程外形态下没有任何内核拦截点，只是声明与展示，而确认框文案写的是「该插件将获得以下权限」——用户会以为不授权它就做不到 | [plugin-api.md:187](plugin-api.md#L187-L192)、[Kernel.cpp:638](../client/src/xpr/Kernel.cpp#L638-L643)、[RpcDispatcher.cpp:32](../client/src/xpr/RpcDispatcher.cpp#L32-L68) |
| **−3** | **`chat.sendAsUser` 的 `via` 没有跨端**。文档写「每条消息必须带 `via`、内核强制注入、Hub 落库记录 `via` 列、不可伪造或省略」；实现只在 `HostCallbacks::sendMessage` 里给**本地视图** `appendLocal(..., via)` 加角标，网络发送 `m_net->sendMessage(conv, text)` 不带 via，服务端代码里 `grep via` 无任何命中。代码注释自己也承认「跨端标记需要协议层与 Hub 配合」 | [MainWindow.cpp:209](../client/src/ui/MainWindow.cpp#L209-L224)、[plugin-api.md:187](plugin-api.md#L187-L192) |
| **−2** | **管道在并发时 fail-open + 发送被静默丢弃**。`Pipeline::run` 在 `m_running` 时直接 `done(DefaultPass)`，不排队、不拒绝，任何新调用方都会跳过全部中间件放行；当前唯一调用方 `MainWindow::sendCurrent` 靠前置 `pipelineBusy()` 自己挡，结果是在上一条还在管道里时按回车**什么都不发生**（不发、不提示、输入框不清），既不安全也不友好 | [Pipeline.cpp:33](../client/src/xpr/Pipeline.cpp#L33-L38)、[MainWindow.cpp:1240](../client/src/ui/MainWindow.cpp#L1240-L1241) |
| **−2** | **未就绪/失联插件在管道里的处理不成立**。`pipelineParticipants` 只要求 `host->channel()` 非空，不检查 `state == Ready`——RPC 进程在握手前就已经有了 `m_rpc`，会被管道命中并写入请求；`host.ping` 无响应（2 s）只写一条日志，不改状态、不 kill、不重启，挂死插件会一直保持 `Ready`，每条消息在它身上吃掉 80 ms，总预算 120 ms 下排在后面的插件可能直接没机会跑 | [Kernel.cpp:651](../client/src/xpr/Kernel.cpp#L651-L689)、[Kernel.cpp:713](../client/src/xpr/Kernel.cpp#L713-L731) |

### 中等问题（共扣 13 分）

| 扣分 | 问题 | 证据 |
|---|---|---|
| **−8** | **文档/契约漂移**（细分见下） | 见下四小项 |
| 　−3 | 文档列出 13 个事件，实际只有 7 个有发布点；`app.ready`、`conv.opened`、`chat.message.acked`、`file.uploaded`、`theme.changed`、`plugin.error` 这 6 个常量在 `client/src` 里没有任何引用/发布，订阅它们的插件永远收不到，文档也不标「未实现」 | [plugin-api.md:118](plugin-api.md#L118-L138)、[shared/plugin-api.h:43](../shared/plugin-api.h#L43-L55)、[MainWindow.cpp:892](../client/src/ui/MainWindow.cpp#L892)、[MainWindow.cpp:1107](../client/src/ui/MainWindow.cpp#L1107-L1109) |
| 　−2 | 管道契约文档写「单插件 16 ms 硬超时、超时按 pass 放行 + **熔断计数**」；实现是 80 ms 单插件超时、120 ms 总预算（调用方传入）、**没有任何超时计数/熔断/降级** | [plugin-api.md:37](plugin-api.md#L37)、[Kernel.cpp:35](../client/src/xpr/Kernel.cpp#L35)、[MainWindow.cpp:1267](../client/src/ui/MainWindow.cpp#L1267) |
| 　−2 | 文档写 `requires.plugins` 缺失时「延迟启动（不阻塞其余插件）」，实现只做了环检测（且对缺失依赖直接 `continue` 跳过），`Kernel::start()` 完全不看依赖，缺失依赖的插件仍能正常启动 | [plugin-kernel-v1.md:170](plugin-kernel-v1.md#L170)、[plugin-kernel-v1.md:587](plugin-kernel-v1.md#L587)、[Kernel.cpp:325](../client/src/xpr/Kernel.cpp#L325-L350)、[Kernel.cpp:442](../client/src/xpr/Kernel.cpp#L442-L503) |
| 　−1 | 文档写 `-32003` 错误带 `data.required` 权限名；`RpcChannel::encodeError` 只输出 `{code, message}`，所有 `sendError(...)` 调用都没有 data。另 `docs/plugin.md` 写 id 规则是「小写字母/数字/连字符」，`isValidPluginId` 实际用 `QChar::isLetterOrNumber()`，允许大写、下划线和 Unicode 字母（官方 `ExPluginManager` 自己就带大写） | [plugin-api.md:111](plugin-api.md#L111)、[RpcChannel.cpp:54](../client/src/xpr/RpcChannel.cpp#L54-L65)、[plugin.md:50](plugin.md#L50)、[ManifestValidator.cpp:63](../client/src/xpr/ManifestValidator.cpp#L63-L70) |
| **−3** | **官方 Hub 插件仍未接入 XPR（第二轮 −3 未改）**。`dist/TYChat-Hub-Plugin/plugin.json` 没有 `stdio: "rpc"`，`backend.cpp` 也没有 `plugin.hello` / `--host-bridge` 实现；唯一真实插件仍是 `Legacy`，内核的权限、RPC、事件、管道对官方生产路径零生效 | [plugin.json](../dist/TYChat-Hub-Plugin/plugin.json)、`client/tools/backend.cpp`（无 bridge 相关符号） |
| **−2** | **`Kernel` 继续变胖、命名层次未收口、注释过期**。`Kernel.cpp` 从第二轮的 794 行涨到 **812 行**，方案自定的「超 600 行即视为信号」被越拉越远；`PluginManager` 门面仍在（注释写「M5 删除」，而文档头部已写 M0–M6 全部落地）；`RpcDispatcher.h` 仍写「权限策略（M2）：只记录不拦截」，与现在的强制实现相反 | [Kernel.cpp](../client/src/xpr/Kernel.cpp)、[plugin-kernel-review-round2.md:69](plugin-kernel-review-round2.md#L69)、[plugin-kernel-v1.md:607](plugin-kernel-v1.md#L607)、[RpcDispatcher.h:24](../client/src/xpr/RpcDispatcher.h#L24-L25) |

### 轻微问题（共扣 5 分）

| 扣分 | 问题 |
|---|---|
| **−2** | **现有测试不是全绿**。运行 `build/client/bin/tychat-tests.exe` 总计失败 2 项，均在 `[plugin]`：`test_plugin.cpp:608 mgr.legacy` 与 `:628 hub.legacy`——原因是 `dist/TYChat` 与 `dist/TYChat-Hub-Plugin` 的样本清单已经带上 `apiVersion: 1`（`legacy=false`），断言仍按旧样本期待 `legacy=true`。此外所有真实 QProcess 管道用例、崩溃端到端与 SDK 端到端在评审环境被跳过（沙箱拒绝创建子进程管道），进程外行为本轮无法实测 |
| **−1** | **启动入口的信任确认不统一**。带 `ui.menu` 的插件走 `runPluginMenuAction` 会弹确认框；没有 `ui.menu` 的 server 插件走 `MainWindow.cpp:606-615` 的默认「启动服务端」入口，直接 `m_plugins->launch()`，不确认、不提示；`PluginManager::launch()` 自身也不做任何信任检查（RPC 调用会被拒，但未确认的二进制已经跑起来了） |
| **−1** | **握手/协议校验宽松**。`ProcessHost::handleHello` 收到任意 `plugin.hello` 就置 `Ready`，不校验 `apiVersion` 或 `pluginId`；`Kernel::onHandshake` 第一行 `Q_UNUSED(hello)`；重复 hello 会重复 emit `handshaked`/重新下发 welcome。`RpcChannel::dispatch` 不校验 `jsonrpc: "2.0"` 字段 |
| **−1** | **小项合并**：`EventBus` 队满丢最旧只计数（`droppedCount` 全仓无消费者/无日志）；`host.config.get/set` 无 key 长度/字符校验（key 可带 `/`）无权限；`host.storage.set` 整文件截断重写非原子；`Kernel::restart` 用 `killNow()`（不发 `host.shutdown`，且旧 host 会先记一条「自动重启」日志）；`killNow()` 在主线程 `waitForFinished(2000)`，多插件场景会卡 UI |

## 做得好的地方（不扣分）

1. **权限强制真的落地了**：`checkPermission` 三查 fail-closed（未注入 TrustStore → 哈希不符 → grants 不含），拒绝时回 `-32003` 并写日志；`permissionsMode` 已从契约删除，插件不能自选宽松模式。受控方法（`host.notify` / `conv.list` / `chat.history` / `chat.sendAsUser` / `host.storage.get|set`）调用点全部过检查。
2. **信任确认 UI 到位**：首次/清单变更弹框，列出权限通俗说明、变更警告、清单指纹前 16 位；哈希只认 `plugin.json` 原始字节，清单变了必须重新确认。
3. **进程托管完整**：工作目录设为插件目录、stdio 默认 inherit 兼容老交互式插件（并主动关 stdin 防阻塞）、RPC 模式单行 1 MiB 上限 + 握手超时、崩溃 1s/2s/3s 退避重启 + 窗口内 3 次熔断、优雅停止序 `host.shutdown → terminate → kill`；非 ASCII 路径给出明确警告。
4. **扫描/对账扎实**：线程池异步扫描 + generation 校验、增量对账保留运行实例、`NeedsRestart` 标记、依赖环三色 DFS 拒绝、监听防缺失目录清理、`resolveInside` 用 canonical 路径 + 分隔符比较。
5. **事件与数据边界**：事件队列 512 上限且异步 flush；`messageToEvent` / `conversationToEvent` 白名单投影；`chat.sendAsUser` 在本地视图带 via 角标；插件日志 2000 行环形缓冲。
6. **测试底子在**：本地运行除 2 项过时 legacy 断言外，其余 11 个套件全绿（protocol 56、netclient 28、discovery 28、session 50、pluginmenu 18、m2 22、m3 12、m4 26、m4.5 41、fileclient 23、render 21、rpc 17）；崩溃→重启→熔断的端到端用例已写（见 [test_rpc.cpp:676](../client/tests/test_rpc.cpp#L676-L755)）。

## 评审范围与限制

- 本轮实际运行了 `build/client/bin/tychat-tests.exe`。结果：**总计失败 2 项**（上述 legacy 断言）；`[rpc]` 日志明确写出「当前环境无法创建子进程管道，已跳过 3 个进程用例」「跳过端到端测试（node 不可用）」，即真实进程、SDK 与端到端链路本轮**只做了静态审查，没有运行验证**。
- 受影响的结论（停止后被重启、握手前入管道、挂死插件、孤儿进程）基于源码状态机推演，未经真进程复现；建议在桌面/CI 环境用补充用例验证后再定修复优先级。
- 第二轮评审文件保留在 [plugin-kernel-review-round2.md](plugin-kernel-review-round2.md)，对比时注意其基线为 12-14 M4.5（3401 行），本轮为 12-16（3507 行）。

## 优先修复 Top 6

1. **修状态机**：`stop()` 里停 `m_readyTimer` 并记录「用户请求停止」标志（不要再用当前 state 反推）；`onReadyTimeout()` 只在 `Starting/Handshaking` 状态生效；`onFinished()` 依据请求停止标志决定是否进自动重启；`killNow()` 用于终态（Failed/Stopping）时不要触发重启。
2. **补 Job Object**：`CreateJobObject` + `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`（顺带解决孤儿进程）+ 内存/进程数上限，超限 kill 并标 `Failed`；给 QProcess 写缓冲/挂死插件设上限与停顿处置。
3. **管道只选 Ready**：`pipelineParticipants` 加 `state == Ready`；`host.ping` 无响应达到阈值把插件标为失联（停管道、进 `Crashed`/重启流程）；并发管道改为小队列（上限 2~4，满则明确回 `drop` 或拒绝）而不是直接 Pass，UI 不要静默吞回车。
4. **把权限契约做实**：确认框改为逐项勾选（至少 `chat.sendAsUser` 默认不勾）；面板加撤销/修改授权；`via` 进协议与 Hub 落库（或在文档里降级为「仅本地角标」）；把非受控权限在文档/确认框里标明「仅声明，进程内无法强制」。
5. **文档与实现对齐**：13 个事件表里把未发布的 6 个标「未实现」或补发布；管道超时数值/熔断说明改成 80 ms/120 ms 或实现熔断；`requires.plugins` 延迟启动要么实现、要么改文档；错误对象补 `data.required`；统一 id 字符集规则；删掉/改写过期注释。
6. **接入官方 Hub 插件**：给 `plugin.json` 加 `stdio: "rpc"`、在 `TYChat-backend.exe` 里实现最小 `plugin.hello` + 事件/管道转发，让内核在生产路径上真的跑起来；顺手修掉 `test_plugin.cpp` 两条过时 legacy 断言。
