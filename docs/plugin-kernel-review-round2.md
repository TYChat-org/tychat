# XPR 插件内核评审（第二轮 · 落地后）

> 评审对象：`client/src/xpr/`（3401 行、22 个文件，M4.5 阶段）+ `docs/plugin-kernel-v1.md`
> 评审方法：逐文件读实现，重点核对第一轮评审意见的落地情况
> 评审时间：2026-12-14
>
> **结论：68 / 100。骨架 90 分，安全实现 40 分，官方插件落地 50 分，加权 68。**

| 维度 | 得分 | 说明 |
|---|---|---|
| 架构与边界 | 20 / 25 | 边界清晰，但内核在长胖 |
| 代码质量 | 12 / 15 | 防御到位，有上限与环形缓冲 |
| 安全与权限 | 6 / 20 | **最弱的一环** |
| 稳定性 | 13 / 15 | 熔断/退避/超时/状态机都齐 |
| 落地程度 | 4 / 10 | 官方插件没用上新能力 |
| 测试 | 8 / 10 | 252 项，缺端到端崩溃链路 |
| 文档 | 3 / 5 | 齐全但已漂移 |
| 命名与可维护性 | 2 / 5 | 三层并存 |

---

## 一、主要扣分点

### 1. 权限系统形同虚设（−12，最重）

`RpcDispatcher::checkPermission` 的全部逻辑：

```cpp
if (manifest.permissions.contains(permission)) return true;   // 清单里自己写了就放行
```

**插件自己在 `plugin.json` 里写 `"permissions": ["chat.send"]`，就自动获得这个权限。**

更糟的是 `permissionsMode` 也是插件自己声明的——插件的清单写 `"advisory"` 就永远不被拦截。

`TrustStore`（清单哈希信任）被 `Kernel` 创建了，但**整个代码库里没有任何地方用它做权限判定**（只有 `Kernel.cpp` 里的 `new SettingsTrustStore()` 和 `setTrustStore()`）。

方案第 11 节写的是「首次启用时弹确认框，结果写 `trusted/<id>`」——这个环节没实现。

**修法**：

```cpp
// 伪代码
bool authorized = trustStore->isTrusted(pluginId, manifestHash)
                  && trustStore->granted(pluginId).contains(permission);
if (!authorized) → -32003，并在面板上提示「插件请求了 X 权限，未授权」
```

- 清单只负责**声明**，不负责**授予**
- 首次启用 / 清单哈希变化时弹确认框，用户勾选后写 TrustStore
- `permissionsMode` 从清单字段里删掉，由内核统一决定（别再让插件自选宽松模式）

### 2. 没有插件资源限制（−5）

查遍 `xpr/` 没有 Job Object、没有内存/CPU 配额。一个 `while(true){}` 的插件能把整机拖死，内核只能看着。

RPC 行有 1 MiB 上限（`RpcChannel`）、日志有环形缓冲（`PluginLog`），但**进程级资源**完全裸奔。

**修法**（Windows）：`CreateJobObject` + `JOBOBJECT_EXTENDED_LIMIT_INFORMATION`，设 `ProcessMemoryLimit` / `ActiveProcessLimit`，`AssignProcessToJobObject` 后 QProcess 启动即可。超限时 `TerminateJobObject` 并标 `Failed`。

### 3. `chat.send` 没有 "via" 标记（−4）

插件以用户身份发消息，收消息的人看到的就是那个人在说话。内网聊天里这等于允许「插件冒充同事」。

**修法**：消息体加 `via: "<pluginId>"`，主程序渲染成「由 XX 插件代发」的角标；Hub 落库也记一列，或至少在 `chat.recv` 里透传。

### 4. Kernel.cpp 794 行、40 个方法（−5）

方案第 15 节自己定的红线是「`Kernel.cpp` 超 600 行即视为信号」。现在 **794 行，超了 32%**，M4.5 还在往里加。

扫描、生命周期、事件、管道、权限、RPC 分发全在同一个类里，说明「内核职责」的边界已经开始漂移。

**修法**：按职责拆成 `Kernel`（生命周期 + 门面）/ `ScanService` / `EventRouter` / `RpcRouter`，`Kernel` 只做编排。

### 5. 官方 Hub 插件没用上 XPR 的能力（−3）

`dist/TYChat-Hub-Plugin/plugin.json` 里**没有 `stdio` 字段** → 默认 `inherit` → 不握手 → `Legacy` → **零 RPC、零事件、零管道**。

XPR 3400 行做的这一切，对唯一一个真实插件完全没生效；它仍然是「启动并失联」。这套框架目前的价值只体现在测试和 SDK 上。

（只扣 3 分，因为 legacy 兼容是有意设计；但作为官方插件，至少该做个示范。至少让 hub 走一遍 `stdio: "rpc"` 发个 `status` 查询回来，证明链路通。）

### 6. 缺端到端崩溃链路测试（−2）

`[rpc]` 37 项测了帧、超时、配对；`[m4.5]` 35 项测了管道和权限。但没有一项测试「插件启动 → 崩溃 → 自动重启 → 连续崩溃 → 熔断 → 面板显示 Failed → 手动重启」这条完整链路。

`ProcessHost` 的状态机只在单元层面被验证。

**修法**：写一个「自杀插件」（启动后 N 毫秒 `process.exit(1)`），跑一遍完整链路，断言状态序列。

### 7. 文档已经漂移（−3）

`docs/plugin-kernel-v1.md` 写的是「设计定稿，待实施」，但代码已经到 M4.5。文档里的状态机、事件表、权限章节和实现不一致（比如权限那节描述的确认框不存在）。

**读文档的人会被误导**，比没有文档更糟。建议每节加「状态：已实现 / 部分实现 / 未实现」标记。

### 8. 三层命名并存（−2）

`ExPlugin/` 目录 + `xpr::` 命名空间 + `PluginManager` 兼容门面，同一件事三个名字。门面承诺 M5 删除，现在还在，且 `PluginInfo` 与 `Manifest` 两套结构并存。

### 9. 中文路径没有防御（−2）

Hub 上刚踩过：node 在中文路径下写 `%APPDATA%` 会 EPERM。内核启动插件时不检测工作目录是否含非 ASCII，也不提示。内网机器上中文路径很常见。

---

## 二、做得好的地方（这 68 分不是白给的）

1. **边界守得住**：`EventBus` 注释写明「总线不关心 payload 内容」；`MainWindow` 用 `messageToEvent()` 显式投影而不是透传协议 body——第一轮 P1-4 的建议真的落地了。
2. **事件异步化**：`EventBus` 是队列 + 上限 + 丢最旧，主线程不等插件（第一轮 P0-4 采纳）。
3. **进程管理完整**：熔断、退避、`readyTimeout` 超时直接 kill、优雅退出序。
4. **防御意识强**：RPC 单行 1 MiB、缓冲区超限清空、日志环形缓冲、路径越界校验。
5. **测试量扎实**：252 项，覆盖清单 / 进程 / RPC / 事件 / 槽位 / 管道 / 权限。
6. **兼容层做得对**：v1 清单零改动可用，legacy 路径明确。
7. **第一轮 P0 四条全部落地**：stdio 默认 inherit、resolveInside 前缀修复、scan 增量对账、事件异步 + 管道同步。

---

## 三、补到 85+ 的路线

| 优先级 | 动作 | 预计加分 |
|---|---|---|
| P0 | 权限改为「用户授权」：清单只声明，授权记录在 TrustStore；未授权一律 `-32003`，首次启用弹确认框 | +8 |
| P0 | `permissionsMode` 由内核决定，插件不能自选 | +2 |
| P1 | 插件进程加 Job Object（内存/CPU/句柄上限），超限 kill + 标 `Failed` | +3 |
| P1 | `chat.send` 加 `via` 标记，UI 渲染「由 XX 插件代发」 | +2 |
| P2 | Kernel 拆分：生命周期 / 扫描 / 事件路由分家 | +2 |
| P2 | 补一条真进程端到端测试（崩溃→熔断→重启） | +1 |
| P3 | 文档标「已实现 / 未实现」 | +1 |

---

## 四、一句话

**架构判断是对的（90 分骨架），但「安全」这一块是空的（40 分实现），加上官方插件还没真正用上它（50 分落地）——加权 68。**

现在是一个**结构漂亮但还没拧上安全锁**的框架：能用、能测、能写插件，但**不能把不受信任的第三方插件丢进去**。

优先级很明确：**先补权限门控，其次 Job Object，再次 Hub 示范接入 RPC**。这三件事做完，下次可以给到 85。
