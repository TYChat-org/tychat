# XPR 方案审查意见

> 审阅对象：`docs/plugin-kernel-v1.md`（v1 定稿）+ `client/src/xpr/` 已落地原型
> 审阅依据：逐条对照现有代码（`PluginManager`、`MainWindow` 插件接入点、`Kernel`/`ManifestValidator`、`hub.js`、`backend.cpp`）
> 结论：**方向和边界判断是对的，但有 4 处会在 M1/M2 直接出问题，建议在动 ProcessHost 之前先修。**

---

## 0. 先说做得对的（避免改坏）

这四条是整份方案的骨架，后续修改不要动摇：

1. **内核不认业务**（第 2 节硬约束 1）——这条守住了，内核才不会长成第二个 MainWindow。
2. **4.3 节明说 widget 不外移**——"收益来自事件与管道，不来自 widget 搬家"，这个判断很关键，很多插件化方案就死在这。
3. **槽位只开 6 个、宁少勿多**（10.1）——槽位一旦发布不能改名，克制是对的。
4. **内置管理器自举为渲染器**（4.1）——保证插件全坏时用户仍有修复入口，这是必须的。

下面按「会出事 → 设计风险 → 细节」排。

---

## P0 · 动 ProcessHost 之前必须先解决

### P0-1 现有 Hub 插件会被 stdio 桥接挂死

**方案依据**：第 8 节「通道：插件进程 `stdin`（入）、`stdout`（出）」。
**现状事实**：

- `client/tools/backend.cpp:98` —— `TYChat-backend.exe` 是**交互式 CLI**，用 `std::getline(std::cin, s)` 逐个问答收集端口/邀请码/库路径，`backend.cpp:300` 还有 `std::getchar()` 等按键。
- `server/hub.js` 有 **16 处 `console.log`**（启动横幅、状态行），全部走 stdout。

**后果**：内核一旦接管 stdin/stdout 做 NDJSON：

1. backend 的交互提示被当日志吞掉，用户看不到原来那个选端口的界面；
2. 更糟的是 backend 仍在 `getline(cin)` 等输入，而 stdin 已被内核占用 → **插件永远不握手** → 5 s 后按第 7 节规则变 `Ready(legacy)`，但进程实际挂在等输入上，既不能优雅退出也没法重启恢复。

**建议**：

```jsonc
"runtime": {
  "type": "process",
  "entry": "TYChat-backend.exe",
  "stdio": "inherit"   // inherit（默认，不桥接）| rpc（桥接 NDJSON）
}
```

- **默认 `inherit`**：保持 v1 行为（`startDetached` 等价），stdin/stdout 直连控制台，Hub 插件零改动可用。
- 只有显式声明 `"stdio": "rpc"` 的插件才接管管道；届时 backend 需要新的 `--host-bridge` 模式（方案 6.1 示例里已经写了这个参数，但没有把它和 stdio 策略挂上钩）。
- `readyTimeoutMs` 超时后**不要**只标 legacy，同时要 kill 掉进程——否则就是上面那种吊死状态。

### P0-2 `resolveInside` 存在路径前缀穿越（真 bug）

**代码**：`client/src/xpr/ManifestValidator.cpp:46`

```cpp
if (!canonicalAbs.startsWith(canonicalDir, Qt::CaseInsensitive)) return QString();
```

**问题**：`C:/app/ExPlugin/hub2/evil.exe` 的 canonical 路径以 `C:/app/ExPlugin/hub` 开头 → **判定为"在 hub 目录内"**。当前 `ExPlugin/` 下只有 `hub` 和 `ExPluginManager`，暂时撞不上，但这是个可利用的越界读。

**修法**（任选，建议第一种）：

```cpp
// 1) 拼分隔符再比较
const QString prefix = canonicalDir.endsWith('/') ? canonicalDir : canonicalDir + '/';
if (!canonicalAbs.startsWith(prefix, Qt::CaseInsensitive)) return QString();
if (canonicalAbs == canonicalDir) return QString(); // 目录本身不算文件

// 2) 或语义更直观：相对路径不得以 .. 开头
const QString rel = QDir(canonicalDir).relativeFilePath(canonicalAbs);
if (rel.isEmpty() || rel.startsWith("..")) return QString();
```

**测试用例**（加进第 14 节"路径穿越"那组）：`entry: "../hub2/x.exe"`、`entry: "../../Windows/System32/cmd.exe"`、`file: "panel/../../x.html"`，三条都必须被拒。

### P0-3 `Kernel::scan()` 会清空运行中插件的一切

**代码**：`client/src/xpr/Kernel.cpp:29-30` 直接 `m_manifests.clear(); m_rejections.clear();`
**触发路径**：`client/src/ui/PluginManagerPanel.cpp:115` —— 插件管理页每次刷新都调 `m_mgr->scan(...)`。

**后果**：M1 之后 manifest 里要挂 `state` / `pid` / 日志缓冲 / 订阅表。用户点一下「刷新」→ 全清空 → 后台还在跑的 Hub 变成面板里的孤儿，日志断、状态错、`stop` 找不到实例。

**建议**：把 `scan()` 的语义定成 **reconcile（增量对账）**，趁现在只有 181 行改成本最低：

```text
按 id 建索引：
  目录消失        → 实例标记 Removed，先 stop 再摘掉
  id 相同且清单未变 → 保留实例（state/pid/日志/订阅全保留）
  id 相同但清单哈希变了 → 标记 NeedsRestart，面板提示"清单已更新，需重启"
  新 id           → 新增 Armed
```

同时明确：`scan()` 是**唯一入口**，不要额外加一个 `rescan()` 让人选错。

### P0-4 "同步派发事件"会和 UI 线程打架

**方案依据**：第 9 节末「同步派发」+ 第 8 节「请求超时默认 10s」。

**问题**：`chat.message.inbound` 是同步派发，若某插件订阅了它并触发一次 `chat.send`，内核同步等 10 s 回包 —— 这 10 s 卡在 UI 线程上，整个界面冻结。管道（`host.pipeline.invoke`）同理。

**建议**：把两个概念的执行模型明确分开，这是方案里最需要补的一段：

| 机制 | 执行模型 | 预算 | 失败处理 |
|---|---|---|---|
| 事件（`host.event`） | **异步投递**，不等待回包 | 主线程只做入队，< 1 ms | 队列积压丢最旧 + 记 `plugin.error` |
| 管道（`host.pipeline.invoke`） | **同步**（必须），但只允许纯内存插件 | 单插件 16 ms 硬超时，超时按 `pass` 放行 | 超时降级 + 熔断计数 |

并在文档里写死一句：**"任何在内核主线程上等待插件回包的代码路径都是 bug"**。这条比任何接口设计都重要。

---

## P1 · 设计层面建议修改

### P1-1 `Ready(legacy)` 是把两个状态塞进一个名字

第 7 节状态机里 `Starting → Handshaking → Ready`，又说超时未握手变 `Ready(legacy)`。`Ready` 意味着"可收事件、可调 RPC"，`legacy` 意味着"两者都不行"——同一个状态两种含义，后续所有 `if (state == Ready)` 都要再叠一个 `&& !legacy`，flag 会蔓延到每个调用点。

**建议**：独立成 `Legacy`（或叫 `Running`）状态，语义 = "进程活着，但无 RPC 通道"，`EventBus` / `RpcChannel` 见到它就跳过。状态机图里直接画出来。

### P1-2 权限从"只记录"切到"真拦截"是破坏性变更，缺迁移路径

第 11 节：M1–M3 只记录，M4 起未授权返回 `-32003` 并弹确认框。

**问题**：M4 上线那天，所有已装插件会同时从"能跑"变成"可能被拒"，而用户没有任何预警。方案自己说"避免重构期把现有 hub 拦死"，但没写 M4 怎么不拦死。

**建议**：

1. **影子模式**：M4 先只记录"本会被拒绝的调用"（写日志 + 面板红点），观察一个版本周期，再开真拦截。
2. 清单加 `"permissionsMode": "strict" | "advisory"`，官方插件用 `advisory` 过渡。
3. 信任哈希（11 节末尾）已有，把"清单哈希变化 → 重新确认"限定为**权限集合变化时**才弹窗，纯文案改动别打扰用户。

### P1-3 `chat.send` 允许"以用户身份发消息"，没有防伪

第 8.1 节 `chat.send` 权限："以用户身份发消息"。内网聊天里这意味着任何插件都能伪装成同事说话，而且收发双方都看不出来。

**建议**（三选一，建议前两个都做）：

1. **v1 直接只读**：插件只能 `chat.history` / `conv.list`，发消息留到 v2 再议。
2. 若必须保留：消息体加 `via: "<pluginId>"`，主程序渲染成「由 XX 插件代发」的角标，Hub 落库也记一列。
3. 权限名改成 `chat.sendAsUser`，名字里带"替身"，让用户签确认框时能看懂。

这条建议进第 15 节风险表，属于安全红线，不是可用性问题。

### P1-4 "payload 复用协议 body" 会把协议结构泄露成插件契约

第 9 节："payload 一律复用协议 body 结构，不新造模型"。省事，但等于承诺：**协议 body 的每个字段都是插件 ABI**。将来协议加字段、改字段名（`reply_to` → `replyTo`），所有第三方插件同时破。

**建议**：复用是**实现手段**，不是契约承诺。做法：

- `docs/plugin-api.md` 里冻结一份"事件 payload 子集"，只列插件可见字段；
- `EventBus` 派发前做一次显式投影（白名单拷贝），而不是 `env.body` 直接透传；
- 协议改动只影响投影层，插件契约稳定。

### P1-5 `requires.plugins` 没有环检测

第 6.2 节："依赖缺失则延迟启动"。若 A 依赖 B、B 依赖 A，两者永远停在 Pending，用户看到的是"两个插件转圈"。

**建议**：扫描完做一次拓扑排序，检出环 → 环上所有插件 `Rejected("循环依赖：A → B → A")`，面板直接显示链条。

### P1-6 `chat.composer.toolbar` 的按钮没有对应的 host→plugin 方法

10.1 节允许插件往输入框工具条加按钮，"按钮（触发 RPC）"，但 8.2 的 host→plugin 方法表里只有 `host.welcome` / `host.event` / `host.pipeline.invoke` / `host.ping` / `host.shutdown`。**按钮点了发什么？**

**建议**：补 `host.ui.action`：

```jsonc
// host → plugin
{ "method": "host.ui.action", "params": { "slot": "chat.composer.toolbar",
  "actionId": "emoji.picker", "context": { "conversationId": "dm:u_a:u_b" } } }
```

返回值要么是空（插件自己用别的 RPC 做事），要么 `{ "insertText": "..." }` 让主程序填进输入框。同时规定：按钮的 `actionId` 必须在清单 `contributes.menus[].id` 里登记过，否则不渲染。

### P1-7 `kv` 渲染器的数据结构没定义

10.2 节说"插件只交键值数组"，但没给 schema：是 `[{"label":"x","value":"y"}]` 还是 `[["x","y"]]`？`ui.panel.update` 的 `html|kv` 二选一，和 `contributes.panels` 的静态声明怎么配合（首次打开才拉，还是 Ready 就推）？

**建议**：直接写死，别留解释空间：

```jsonc
// ui.panel.update params
{ "panelId": "hub.panel",
  "kind": "kv",                          // 二选一，和 kind=html 互斥
  "rows": [ { "label": "监听端口", "value": "8418", "level": "info" } ] }
```

并规定：**面板首次可见时才发 `host.panel.pull` 要数据**，禁止 Ready 阶段主动推（13 个插件各推一份 HTML，启动会肉眼可见地卡）。

### P1-8 M1 换了进程模型，UI 文案和信号必须同批改

`client/src/ui/MainWindow.cpp:387` 现在是：

```cpp
setStatusText(QStringLiteral("已启动 %1，请查看弹出的窗口").arg(plugin.name));
```

M1 用受管 QProcess 之后，`launch()` 返回 true 不代表起来了，可能 1 秒后 `Crashed`。这句话会骗用户。

**建议**：M1 同一批里改掉：

- `Kernel` 增加 `void pluginStateChanged(const QString &id, PluginState state, const QString &detail)`；
- 状态栏文案改成「正在启动 %1…」，由 `pluginStateChanged` 更新成「%1 已就绪」或「%1 启动失败：…」；
- `PluginManager::launch` 的返回值语义写进注释：**"已提交启动请求"，不等于 Ready**。

---

## P2 · 细节与一致性

### P2-1 `expandPath` 变量表不全，且应和文档同源

`Kernel::expandPath`（`Kernel.cpp:163-170`）只展开 6 个变量，缺 `%PROGRAMDATA%`、`%SYSTEMROOT%`、`%PUBLIC%`。插件菜单 `open` 动作用得到。

**建议**：变量清单挪到 `shared/plugin-api.h`（方案 13 节 M5 已经计划了这个头文件，提前用上），`docs/plugin-api.md` 引用同一份表，代码与文档就不会漂。

### P2-2 装完插件要重启主程序，这个体验短板可以顺手补掉

README 现在写着"装完 Hub 插件后**重启主程序**"。既然 M1 有 Kernel、M2 有事件，加 `QFileSystemWatcher` 监听 `ExPlugin/`，变化后 `Kernel::scan()`（已经改成 reconcile 了）→ 菜单自动刷新，成本不到 50 行。

建议排进 M2，别排 M4——越晚改动面越大。

### P2-3 方案里有两处"会过期的事实"和一处与实现不符

1. 第 108 行 + 第 427 行都写死"**28 个现有基名**"。这个数字一定会过期，过期后读的人会怀疑整份方案的可信度。改成规则陈述："构建脚本按文件 basename 生成 `.o`，新增文件名必须全项目唯一"，数字让脚本自己去查。
2. 第 43 行说"`tool` 至今不加载"——**不准确**。旧 `PluginManager::launch` 只拒绝 `builtin`，`MainWindow.cpp:332` 的菜单循环对**所有**插件（含 `tool`）都生成菜单项。所以历史上 `tool` 只要声明了 `ui.menu` 就能被启动，只是没有专用入口。若不修正这句，M0 的"行为逐像素一致"验收标准会被误判（有人会以为放开 tool 是新功能）。

### P2-4 缺"怎么回滚"

方案 14 个章节没有一个字讲回退。M1–M4 每一步都在改启动路径，一旦 M3 出问题，用户只能重装旧包。

**建议**：每阶段加一行「回退方式」，并且**在构建产物层留一个开关**：

```text
TYCHAT_XPR=0  → 主程序走 v1 路径（门面直连旧实现），至少保留一个大版本
```

M0 因为保留门面天然可回退；M1 之后必须有这个开关兜底。

### P2-5 内核"不许变胖"需要一个可执行的边界，而不只是 600 行

第 15 节写"`Kernel.cpp` 超 600 行即视为信号"，但没说**目录级操作归谁**：现在 `PluginManagerPanel`（454 行）自己实现备份、还原、删除、安装。XPR 之后这些归内核、归面板、还是归 `ExPluginManager` 的 RPC？

**建议**明确写一句职责边界：

> `Kernel` 只读文件系统（扫描/校验/读清单），**不执行任何写操作**（安装/删除/备份/改名一律由 `ExPluginManager` 面板或它的 RPC 完成）。Kernel 的写操作只有一种：`QSettings` 的启用/信任记录。

有了这句，600 行红线才有意义。

---

## 交付节奏建议

### 建议把 M0 和 M1 合并

M0 的产出是"逻辑搬进 `xpr/`，用门面转接"——用户零感知，风险非零（编译漂移、行为漂移、`tool` 误判），单独占一个阶段不划算。合并成 **M0.5「受管进程 + 日志」**：

- 交付即能让用户看到「停止 / 重启 / 看日志 / Crashed(exit=N)」，这是可感知的价值；
- 门面生命周期从 2 个阶段缩短到 1 个，早删早省心；
- 若 P0-1 的 `stdio: "inherit"` 落地，Hub 插件在这一步就能被真正托管起来。

### 建议加 M0.25「契约冻结」

写 `ProcessHost` 之前，先把 `docs/plugin-api.md` 的四张表（RPC 方法 / 事件 / 权限 / 槽位）**冻结并打 tag**。理由：这四张表一旦有第三方插件照着写，就再也改不动了；先文档后代码成本最低。M5 才写文档，等于把最贵的债拖到最后。

---

## 一句话总结

方案的五条设计原则和"widget 不外移"的红线是对的，**不要为了改而改**。真正要动的是四件事：

1. **stdio 默认 `inherit`**（P0-1，否则 Hub 插件挂死）；
2. **`resolveInside` 补分隔符**（P0-2，真 bug）；
3. **`scan()` 改 reconcile**（P0-3，否则刷新击落运行实例）；
4. **事件异步 / 管道同步**（P0-4，否则 UI 冻结）。

其余建议可以按 M 阶段逐步吸收，不必一次改完。
