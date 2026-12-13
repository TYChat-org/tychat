# TYChat

**内网即时聊天工具** —— 不需要外网、不需要域名、不需要安装运行时。

一台机器跑 Hub，其余机器装客户端，同一个局域网内即可单聊、群聊，消息落库、离线补拉。

---

## 特性

- **完全离线可用**：不依赖任何外网服务、DNS 或公网 IP
- **零配置发现**：启动后 UDP 广播自动找到同网段的 Hub
- **服务端零依赖**：Node 24 内置 `net` / `dgram` / `node:sqlite`，无 `node_modules`
- **客户端原生 GUI**：Qt 6 Widgets，Win10 1809+ / Win11
- **单文件安装器**：NSIS 打包，装完即可用，普通用户免管理员权限

## 架构

```
┌──────────────────────┐        ┌──────────────────────┐
│  tychat.exe (Qt 6)   │◄──TCP──►│  node.exe + hub.js   │
│  原生 GUI 客户端      │  :8418  │  消息中转 / 落库      │
└──────────────────────┘        └──────────┬───────────┘
         ▲                                  │
         │ UDP 47811 广播发现                 ▼
         └──────────────────────   SQLite (WAL)
```

- 客户端：Qt 6.8 Widgets + `QTcpSocket` + 自绘气泡委托
- 服务端：Node 24，`net` + `dgram` + `node:sqlite`
- 协议：TCP 上 `[4B 大端长度][UTF-8 JSON]` 帧，详见 [shared/protocol.md](shared/protocol.md)

## 目录结构

```
TYChat/
├── shared/protocol.md      # 协议规范（前后端唯一契约）
├── server/                 # Node 服务端（纯 JS，零 npm 依赖）
├── client/                 # Qt 6 客户端（C++17 / MinGW 13.1.0）
├── installer/              # NSIS 安装器脚本与打包产物
├── scripts/                # 构建与打包脚本（pwsh 7）
└── README.md
```

## 构建环境

| 依赖 | 本机路径 | 说明 |
|---|---|---|
| Node.js | 24.13.0 x64 | 需内置 `node:sqlite`（22.5+） |
| Qt | `D:\Qt\6.8.3\mingw_64` | **必须用 MinGW 套件**，不可与 MSVC 混编 |
| MinGW | `D:\Qt\Tools\mingw1310_64`（GCC 13.1.0） | 与 Qt 官方二进制 ABI 严格匹配 |
| CMake | 4.5+ | 或用 Qt 自带 qmake 作备份 |
| NSIS | `C:\Program Files (x86)\NSIS` 3.13 | 生成单文件安装器 |
| PowerShell | 7.x | 构建脚本 |

### ⚠️ 中文路径限制

项目位于 `D:\我的小项目\TYChat`（路径含中文）。`CMake + mingw32-make` 在此路径下**无法工作**：make 调用 `cmake.exe` 时命令行按 ANSI 代码页转码，中文路径还原失败；`moc.exe` 同样会挂。

因此**唯一官方构建入口是 `scripts/build-client.ps1`** —— 它把工作目录切到 `client/`，只向 `g++` / `moc` / `windres` 传 ASCII 相对路径，彻底绕开编码问题。`client/CMakeLists.txt` 仅作参考保留。

## 快速开始

```powershell
# 一键构建（编译客户端 + 准备 payload + 打安装包）
pwsh -NoProfile -File scripts\build.ps1

# 只跑服务端（开发调试）
node server\hub.js
```

产物：`dist\TYChat-Setup-<version>.exe`

## 开发阶段

| 阶段 | 内容 | 状态 |
|---|---|---|
| M0 | 协议规范、仓库骨架、构建脚手架 | ✅ 完成 |
| M1 | Node 服务端：TCP 帧、鉴权、单聊/群聊、SQLite、UDP 发现 | ⬜ |
| M2 | Qt 客户端核心：网络层、重连状态机、消息模型 | ⬜ |
| M3 | Qt 界面：主窗口、会话列表、气泡、输入框、未读 | ⬜ |
| M4 | 打包：windeployqt、NSIS 安装器、双机联调 | ⬜ |

## 兼容性

- Windows 10 1809 (17763) 及以上
- Windows 11 21H2 及以上
- 低于 1809 的 Win10 需要把 Qt 换成 5.15.2 分支

## 协议要点速查

- 帧：`[uint32 BE 长度][UTF-8 JSON]`，上限 1 MiB
- 排序只看 `seq`（服务端全局单调），不看客户端时间戳
- 去重只看 `id`（客户端生成 UUIDv7）
- 服务端先落库，再回 `chat.ack`
- 心跳 15 s，45 s 无帧判定死链
- 重连退避 1→2→4→8→16→30 s（±20% 抖动）

## License

内部使用。第三方组件：Qt 6.8（LGPLv3，动态链接）、Node.js（MIT）、NSIS（zlib/libpng）。
