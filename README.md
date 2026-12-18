# TYChat

TYChat 是面向内网 / 小团队的聊天工具：**Qt 桌面客户端** + **零 npm 依赖的 Node 服务端（Hub）** +
**进程外插件体系（XPR 客户端 / XPR-Server）** + HTTP 文件传输 + 插件安装器。

本仓（`tychat`）是**伞仓 / 集成仓**：用 git submodule 固定各子项目版本，承载发布脚本、跨仓集成测试与部署文档。
各子项目均为独立仓库：

| 子仓 | 内容 |
|---|---|
| [tychat-protocol](https://github.com/TYChat-org/tychat-protocol) | 协议与契约的唯一事实源：网络协议、XPR 插件契约（`shared/plugin-api.h` / `docs/plugin-api.md`）、文件传输契约、`.xprplugin` / `.zipx` 格式、契约校验脚本 |
| [tychat-client](https://github.com/TYChat-org/tychat-client) | Qt 6.8.3 / C++17 桌面客户端 + XPR 客户端插件内核 |
| [tychat-hub](https://github.com/TYChat-org/tychat-hub) | Node（≥ 22.5，零 npm 依赖）服务端：TCP 协议、SQLite、UDP 发现、文件服务、XPR-Server 插件内核 |
| [tychat-plugin-sdk](https://github.com/TYChat-org/tychat-plugin-sdk) | 客户端插件 JS SDK（`xpr.cjs`）、`.xprplugin` 打包器（`xprpack.cjs`）、插件开发文档、`PingPong` 示例 |
| [tychat-plugins](https://github.com/TYChat-org/tychat-plugins) | 官方插件：文件传输（客户端 `TYChatFileTransfer` + 服务端 `FileTransferServerTool`） |
| [tychat-installer](https://github.com/TYChat-org/tychat-installer) | 安装器源码（C#：客户端安装器 / Hub 插件安装器 / 官方插件安装管理器） |

## 仓库结构

```
tychat/
├── protocol/          tychat-protocol submodule（shared/、docs/、scripts/）
├── client/            tychat-client submodule（含嵌套 third_party/tychat-protocol）
├── hub/               tychat-hub submodule
├── sdk/               tychat-plugin-sdk submodule
├── plugins/           tychat-plugins submodule（file-transfer/{client,server}）
├── installer/         tychat-installer submodule（csharp/、*.iss / *.nsi）
├── integration/test/  跨仓集成测试（官方文件传输插件 ↔ Hub）
├── scripts/           构建、打包、签名、验收、网络测试脚本
├── docs/              deployment.md、reviews/（历史评审归档）
├── LICENSE            GPL-3.0-or-later
└── README.md
```

## 克隆

```powershell
git clone https://github.com/TYChat-org/tychat.git
cd tychat
git submodule update --init --recursive
```

也可以一步 `git clone --recursive ...`；若在含中文的路径下 Git Bash 的递归克隆报
`.git: not a git repository`，请改用上面的分步方式（分步方式已在本机中文路径验证）。

注意：`client/` 自己还嵌套一个 `third_party/tychat-protocol` submodule，递归初始化后客户端才能找到契约头。

## 从源码构建

环境要求：Windows + PowerShell 7（`pwsh`）、Qt 6.8.3 MinGW 套件（默认 `D:\Qt\6.8.3\mingw_64`）、
配套 MinGW（默认 `D:\Qt\Tools\mingw1310_64`）、Node.js ≥ 22.5（在 PATH 中）、
.NET Framework 4 的 `csc.exe`（仅安装器需要）。

```powershell
# 一键构建：客户端 → 测试 → 工具 → 便携目录 → 安装器
pwsh -NoProfile -File scripts\build-all.ps1
pwsh -NoProfile -File scripts\build-all.ps1 -SkipTests -NoInstaller

# 分步
pwsh -NoProfile -File client\scripts\build-client.ps1              # 客户端
pwsh -NoProfile -File client\scripts\build-client.ps1 -Test        # 测试二进制
pwsh -NoProfile -File client\scripts\build-client.ps1 -Tool        # probe（-ToolName filetest 为 filetest）
pwsh -NoProfile -File client\scripts\build-client.ps1 -Backend     # Hub 启动器（TYChat-backend.exe）
pwsh -NoProfile -File scripts\package.ps1                          # dist\TYChat 便携目录
pwsh -NoProfile -File scripts\package.ps1 -HubPlugin               # dist\TYChat-Hub-Plugin
pwsh -NoProfile -File scripts\build-installer.ps1                  # 安装器（-OfficialPlugins / -Hub / -Uninstaller）
```

产物：`client\build\client\bin\`（exe / 测试 / 工具）、`dist\TYChat\`（便携客户端）、
`dist\TYChat-Setup-0.1.0.exe`、`dist\TYChat-Hub-Setup.exe`、`dist\TYChat-OfficialPlugins-Setup.exe`、
`dist\TYChat-Hub-Plugin\`。

> 中文路径注意：MinGW 对含中文的绝对路径有坑，`build-client.ps1` 已内置处理；请尽量使用相对路径，
> 或把仓库放在纯 ASCII 路径下。

## 测试

```powershell
# 契约 / 夹具一致性
node protocol\scripts\check-contract.mjs
node scripts\check-fixtures.mjs

# Hub + 跨仓集成（官方文件传输插件 ↔ Hub，共 214 项）
node --test --test-isolation=none "hub/test/*.test.js" "integration/test/*.test.js"

# 客户端（需先构建测试二进制）
$env:QT_PLUGIN_PATH = 'D:\Qt\6.8.3\mingw_64\plugins'
$env:QT_QPA_PLATFORM = 'offscreen'
client\build\client\bin\tychat-tests.exe

# JS SDK 自测（21 项）
node sdk\selftest.cjs

# 官方文件传输客户端插件自测（7 项）
node --test plugins\file-transfer\client\test.cjs

# 全链路验收（需先 build-all；含真实 Hub 联调、安装包检查）
pwsh -NoProfile -File scripts\acceptance.ps1
```

## 插件与文件传输概要

- 客户端插件安装在 `<TYChat 安装目录>\ExPlugin\<id>\`；服务端插件安装在
  `<Hub 数据目录>\ServerExPlugin\<id>\`，默认**不信任**，需在 Hub 控制台 `trust <id>` 并重启。
- 官方文件传输由 `plugins` 仓的两个插件组成：客户端 `TYChatFileTransfer`（自己用 Node 做 HTTP/Range 传输，
  宿主经 `HostFile*` 代理提供选文件 / 会话参数 / 发消息）与服务端 `FileTransferServerTool`（提供 `FileTransfer` 能力）。
- `.xprplugin`（单文件插件包，支持加密与服务端包）与 `.zipx`（插件集合）格式见 protocol 仓
  `docs/xprplugin-format.md`；打包器在 sdk 仓；安装管理在 installer 仓。

## 文档导航

- 协议与契约：`protocol/shared/protocol.md`、`protocol/docs/plugin-api.md`、`protocol/docs/file-transfer-contract.md`、
  `protocol/docs/xprplugin-format.md`
- 客户端插件内核设计：`client/docs/plugin-kernel-v1.md`
- 插件开发：`sdk/README.md`、`sdk/docs/plugin-guide.md`、`sdk/docs/plugin.md`
- 服务端插件内核：`hub/docs/server-plugin-kernel.md`
- 部署与运维：`docs/deployment.md`
- 历史评审归档：`docs/reviews/`
- 近期评审与路线图：`docs/xpr-client-review*.md`、`docs/xpr-server-review.md`、`docs/xpr-roadmap.md`
- XPR / XPR-Server 维护交接手册：`docs/handover-xpr.md`

## 开发约定

- **契约变更**：先在 `protocol` 仓修改（常量 + 文档 + 校验脚本）并打新 tag；再更新 `sdk` / `client` / `hub` /
  `plugins`；最后在伞仓更新 submodule 指针并跑全套集成测试与发布。
- 兼容矩阵：当前 protocol `v1.0.0`（XPR `apiVersion = 1`）/ `.xprplugin` 格式 v1；各子仓 README 说明所依赖的契约版本。
- 子仓独立构建、测试与发版；本伞仓只负责固定版本集成与发布编排。

## License

本项目以 **GNU General Public License v3.0 or later（GPL-3.0-or-later）** 发布，详见 [LICENSE](LICENSE)。

第三方组件：Qt 6.8（LGPLv3，动态链接）、Node.js（MIT）。
