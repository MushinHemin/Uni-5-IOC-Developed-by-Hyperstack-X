# Uni Native for macOS

这是 Uni 5.6 Napa Valley 的原生聊天预览。SwiftUI 提供窗口、登录、侧栏和消息界面，AppKit 管理应用生命周期，Foundation 提供 WebSocket，Security 提供钥匙串。应用支持 Apple Silicon，最低系统目标为 macOS 14。

应用由 Finder 直接启动。账号、会话、消息和历史由独立运行的 Uni 5.6 服务端提供，实际通信需要可访问的服务器。远端填支持 WebSocket 的 HTTPS 根地址，如 `https://uni.example.com`。本机测试可用数字回环地址，如 `http://127.0.0.1:3000`。预览版使用本地 ad-hoc 签名，尚未做 Developer ID 签名和 Apple 公证。

## 从 5.6.0 正式版核对的接口

基线为 `6759d91ccfcee7ada8355348f3dd1b4deb80b382`。原有 Web/PWA 位于 `public/`，Express 与 Socket.IO 入口为 `server.js`，原有 Electron 工程位于 `desktop/macos/`。本次新增目录为 `desktop/native-macos/`。

| 功能 | 5.6.0 协议与原生行为 |
| --- | --- |
| 连接 | `/socket.io/?EIO=4&transport=websocket`，Engine.IO 4 握手和心跳，Socket.IO 默认命名空间。远端使用系统 TLS 验证，连接拒绝重定向。 |
| 登录 | 发送 `login {account,password}`，服务端返回 `authSuccess` 或 `authError`。Express 的 Bearer token 由同一 Socket 创建并在断线时撤销。首版聊天使用 Socket，不需要保存 API token。 |
| 会话列表 | 从 `lobby` 读取群聊、在线用户及服务端提供的历史私聊对端 ID，结合 `onlineUsers` 和 `private notification` 更新。首次登录遇到未知姓名的离线对端时显示 ID 短码。 |
| 打开会话 | 群聊发送 `join room`，私聊发送 `open private chat`，接收 `room joined` 及该会话最近的历史记录。 |
| 文字消息 | `chat message {content,clientMessageId}`，服务端先写数据库再确认并广播。客户端按消息 ID 更新，超时提示核对历史。 |
| 退出和断线 | 关闭 Socket 后服务端清理会话身份。客户端清空会话状态，之后用原协议重新登录。用户可以选择在登录成功后按服务器和账号将密码存入系统钥匙串，并在登录页填充或移除。 |

旧客户端支持富媒体和语音、Uni Call、论坛、搜索、通知、公告、已读游标、管理以及资料和创作者功能。本预览中，旧历史里的图片、语音、表情、通话记录显示类型提示。历史使用现有加入会话响应，服务端最多返回 300 条。客户端将单个 WebSocket 消息限制在 32 MiB，富媒体密集的历史可能触发上限。目前部署端需要提供 WebSocket 升级，尚无 HTTP 轮询回退。

协议细节参见 [Engine.IO](https://socket.io/docs/v4/engine-io-protocol/) 和 [Socket.IO](https://socket.io/docs/v4/socket-io-protocol/)。

## 构建与验证

在本目录执行下列命令，使用 macOS Command Line Tools 或 Xcode。构建输出默认位于 `dist/`，也可给构建脚本传入新的输出目录。

```sh
scripts/build-app.sh
open "dist/Uni Native.app"
swift test --disable-xctest --arch arm64
```

执行 `scripts/verify-local.sh` 可增加真实服务端集成测试。在仓库根目录预先按锁文件安装 Node 依赖，或用 `UNI_NODE_ROOT` 指定已有匹配依赖的绝对目录。脚本将服务端源码复制到临时目录，服务仅监听 `127.0.0.1` 的随机端口，使用临时 SQLite 和合成账号。集成测试核对错误密码、会话列表、双账号群聊和私聊、确认回执、会话隔离以及重新登录后的历史。`UNI_NODE_BIN` 可指定所用的 Node 可执行文件。

## 后续优先级

1. 在获授权的预发 HTTPS 实例验证证书、代理升级、睡眠唤醒和账户切换。在稳定签名的测试包上验收钥匙串交互。
2. 补齐分页、精确已读、富媒体和桌面通知，再处理社区和 Uni Call。
3. 完成目标 macOS 版本矩阵、Developer ID 签名、公证及分发设计。
