# XPR-Server 服务端插件引擎评审

> 归档说明（2026-12-18）：历史评审稿，写于拆仓前后；文中路径、行数与实现状态可能随仓库拆分和后续修复变化，最新现状以 `docs/handover-xpr.md` 与代码为准。

> 评审日期：2026-12-16
> 评审对象：`server/kernel/`（manifest / kernel / event-bus / pipeline / registry / trust / process-host），以及 `server/hub.js` 集成点、`server/admin.js` 插件命令、`ServerExPlugin/files/`、`examples/ServerExPlugin/pingpong/`、`docs/server-plugin-kernel.md` 与相关测试
> 代码基线：`58ca77f feat(xpr-server): 落地 S6 —— 进程外插件形态（stdio JSON-RPC）`（服务端目录无未提交改动）

## 结论

**56 / 100（严苛口径）**

一句话：模块骨架、清单校验和测试面明显超出一般 v1 的水平；但故障隔离最核心的两个承诺——「单个插件异常不能拖垮 Hub」和「停用/失败后贡献全部回滚」——在边界路径上都不成立。再加上文档与实现漂移、文件服务默认不可用，现在的它更像「管理员信任下可自用」的 0.x，而不是「可以把第三方插件放心丢进去」的引擎。

## 扣分明细（扣 44 分）

### 严重问题（共扣 27 分）

| 扣分 | 问题 | 证据 |
|---|---|---|
| **−7** | **事件总线的 async 订阅者抛错会让整个 Hub 崩溃**。`flushNow` 只 `try/catch` 同步调用，`record.fn(payload)` 的返回值/Promise 被直接丢弃；async handler reject 会变成 `unhandledRejection`，Node 24 默认直接终止进程。文档承诺的「单回调异常只记录、不打断其他订阅者」只在同步函数下成立 | [event-bus.js:100](../server/kernel/event-bus.js#L100-L107)；探针 2 复现 `unhandledRejection: boom-async-handler` |
| **−5** | **activate 超时/失败后，迟到的副作用不会被回收**。`withTimeout` 超时只是不再等原 Promise，底层仍在跑；之后插件调 `host.provide()` 会重新写回注册表、`host.on()` 会留下无人撤销的订阅。`provide`/`on` 并不检查 entry 是否已 Failed | [kernel.js:412](../server/kernel/kernel.js#L412-L429)、[kernel.js:812](../server/kernel/kernel.js#L812-L832)；探针 1：状态 `Failed` 但 `capability('late.cap')` 非空 |
| **−4** | **生命周期没有并发锁**。`activate` 只在 state 已是 `Active` 时提前返回，两个并发调用会各自加载模块、各自执行 `activate`（进程外会起两个子进程）。`Starting`/`Stopping` 都是可重入的 | [kernel.js:351](../server/kernel/kernel.js#L351-L357)；探针 4：并发两次均返回 `true`，activate 实际执行 2 次 |
| **−3** | **依赖约束不完整**。只在激活时检查一次依赖；停用被依赖插件时依赖它的插件仍保持 `Active`，系统进入「A 依赖 B 但 B 已停」的非法状态。`stopAll` 用的也只是 Map 插入逆序，不是拓扑逆序 | [kernel.js:378](../server/kernel/kernel.js#L378-L387)、[kernel.js:437](../server/kernel/kernel.js#L437-L479)、[kernel.js:729](../server/kernel/kernel.js#L729-L734)；探针 3：停用 `dep` 后 `user` 仍 `Active` |
| **−5** | **管道/事件数据按引用共享，校验可被绕过**。inbound 管道拿到的是 `storedBody` 同一对象；插件返回 `pass` 前直接改 `message.body.text`，落库的就是改后的对象，完全绕过 Hub 对 replace 分支的长度/类型校验。事件发布的是 store 内部消息对象而非文档声称的「白名单投影」 | [pipeline.js:83](../server/kernel/pipeline.js#L83)、[hub.js:837](../server/hub.js#L837-L846)、[hub.js:869](../server/hub.js#L869-L877)、[hub.js:884](../server/hub.js#L884)；探针 5：`pass` 后 text 长度 100000 |
| **−3** | **`server.stopping` 事件实际上永远送不到插件**。主入口 shutdown 先 `await kernel.stopAll()`（撤销全部订阅/停插件），之后 `hub.close()` 才 `publish('server.stopping')`，此时已无订阅者 | [hub.js:488](../server/hub.js#L488)、[hub.js:1231](../server/hub.js#L1231-L1238) |

### 中等问题（共扣 12 分）

| 扣分 | 问题 | 证据 |
|---|---|---|
| **−4** | **进程外宿主资源/环境污染边界缺失**：stdout 行缓冲 `#buffer += chunk` 无上限，插件疯狂输出可 OOM 整个 Hub；`spawn` 继承全量 `process.env` 且不设置 `cwd`（插件里的相对路径会落到 Hub 当前目录）；`hello` 不返回 `apiVersion` 时直接放行，兼容校验形同虚设 | [process-host.js:82](../server/kernel/process-host.js#L82-L86)、[process-host.js:196](../server/kernel/process-host.js#L196)、[kernel.js:551](../server/kernel/kernel.js#L551-L553) |
| **−4** | **文件服务默认不可用，且用户没有被告知如何启用**。默认 `trustPolicy=enforce`，首次启动 `files` 停在 `Armed`，`auth.ok` 下发 `file_port: 0, file_token: null`，文件传输整块失效；必须控制台执行 `trust files` 再重启。这一流程只写在 [server-plugin-kernel.md:325](server-plugin-kernel.md#L325)，README 完全没提，这是首发核心功能的交付回归 | [hub.js:717](../server/hub.js#L717-L727)、[kernel-files-plugin.test.js:111](../server/test/kernel-files-plugin.test.js#L111-L142) |
| **−4** | **文档与实现漂移**。① §4/§6 列的 `host-api.js` 根本不存在；② §11 列出的 `onReady`/`onShutdown`/`sendTo`/`broadcast`/`store.appendMessage`/`http.route`/`http.port`/`ensureTable` 全部未实现且无「规划」标注；③ §5 写 in-process 入口必须 `.js/.cjs`，实际官方 files 插件入口就是 `main.mjs` 且内核不校验扩展名；④ 文档开头写「已全部实施（S0–S6）」 | [server-plugin-kernel.md:80](server-plugin-kernel.md#L80)、[server-plugin-kernel.md:271](server-plugin-kernel.md#L271-L286)、[server-plugin-kernel.md:137](server-plugin-kernel.md#L137)、[server-plugin.json](../ServerExPlugin/files/server-plugin.json) |

### 轻微问题（共扣 5 分）

| 扣分 | 问题 |
|---|---|
| **−1** | 信任只对 `server-plugin.json` 原始字节做哈希；插件代码（`main.mjs` 等）更新不改清单，旧信任继续有效。「信任确认」只锁住了清单文本 |
| **−2** | 可观测性不足：事件队列满 512 时**静默**丢最旧，只累计 `dropped` 而 Hub 从不读取/告警；`plugin.error` 从未发布；审计只记失败的越权尝试、仅 200 条内存环形（`shift` O(n)）、不落盘 |
| **−1** | 能力注册表无冲突规则：多个插件提供同一能力时 `get()` 静默返回最先 provide 的；进程外插件声明 `capabilities` 会占 `providers` 但没有实现对象；配置/信任文件 `writeFileSync` 非原子写 |
| **−1** | 每次 `activate` 都用随机 query 重新 `import` 模块，重复激活会重复执行模块顶层副作用（顶层 `setInterval` 等永久泄漏）；`scan()` 幂等语义是「停掉全部 Active 插件再清空」，运行时调用很危险 |

## 做得好的地方（不扣分）

- **模块划分干净**：manifest / kernel / event-bus / pipeline / registry / trust / process-host 各司其职，约 1900 行核心代码，零 npm 依赖，纯 Node 24 ESM。
- **清单是纯数据**：扫描不执行插件代码；64KB 上限、`apiVersion` 上限拒绝、`resolveInside` 防目录穿越、入口必须存在且是普通文件。
- **HostApi 权限在调用点强制**并有越权审计环；没有把 `DatabaseSync` 漏给插件；进程外 `host.call` 走白名单。
- **管道与事件的基础机制完整**：priority 排序、50ms 总预算、drop/replace 语义、事件队列上限、同步异常隔离、依赖拓扑激活与环检测。
- **迁移兼容做得细**：files 插件迁出后 `auth.ok` 字段名、Range 断点续传、断线撤销 token 都有端到端测试（[kernel-files-plugin.test.js](../server/test/kernel-files-plugin.test.js)）。
- **测试面好**：200 个用例覆盖 S0–S6 主路径。

## 评审范围与限制

- 审查对象：`server/kernel/`（8 个文件）、`server/hub.js` 集成点、`server/admin.js` 插件命令、`ServerExPlugin/files/`、`examples/ServerExPlugin/pingpong/`、`docs/server-plugin-kernel.md`、相关测试 15 个文件。
- `npm test`：**200 个用例，193 通过，7 失败**。7 个失败全部在 `kernel-process.test.js`，根因是评审时会话沙箱禁止 `spawn` 子进程（`spawn EPERM`），**不是已证实的代码缺陷**；因此本报告没有对 S6 进程外形态的运行时表现给出通过结论，只做了静态审查。
- 探针 1–5 的复现脚本在 [xpr-probe.mjs](../build/tmp/xpr-probe.mjs)，只读临时目录，可直接在仓库根目录运行：

  ```bash
  node build/tmp/xpr-probe.mjs
  ```

  探针输出（2026-12-16 实测）：

  ```text
  [探针1] 激活返回: false 状态: Failed 孤儿能力: true registry.list: [{"name":"late.cap","providers":["late"]}]
  [探针2] unhandledRejection: boom-async-handler
  [探针2] 事件已派发，unhandledRejection 次数: 1
  [探针3] 停用 dep 前: {"dep":"Active","user":"Active"} 后: {"dep":"Stopped","user":"Active"}
  [探针4] 并发两次 activate 结果: true true activate 实际执行次数: 2
  [探针5] 管道返回: pass 入参对象 text 长度: 100000
  ```

## 优先修复 Top 5

1. 事件总线用 `Promise.resolve(fn(payload)).catch(...)` 包裹异步结果，并发布 `plugin.error`；Hub 侧加 `unhandledRejection` 日志兜底。
2. 给每个插件加「状态锁 + generation token」：超时/失败后旧 generation 的 host 对象立即失效，拒绝任何迟到的 `provide`/`on`/`onPipeline`；并发 `activate`/`deactivate` 串行化。
3. 管道和事件 payload 传副本或冻结对象，落库/广播只认 `replace` 返回的新对象；事件只发白名单投影字段。
4. 建立依赖反向索引：停用被依赖插件时级联处理依赖者，`stopAll` 按拓扑逆序；shutdown 顺序改为先发 `server.stopping` 再 `stopAll`。
5. 补 README 的 `trust files` 首次启用指引，并同步 §11 HostApi 与实际实现（未实现项明确标「规划」）。
