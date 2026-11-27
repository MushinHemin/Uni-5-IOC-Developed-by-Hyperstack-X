# Uni Native 0.2.0 · Visual Convergence

原生 macOS 客户端沿用 Uni 5.6 Napa Valley Web 的 Sonoma 壁纸、原始 U 标识和图标路径。SwiftUI 与 AppKit 实现窗口、可访问控件及交互，首页三张卡片使用原 Web 算法的 Metal 实现，其他材质由系统材质、壁纸采样、描边和半透明层合成。应用从 Finder 独立启动，实际登录及通信需要 Uni 5.6 服务端。最低构建目标为 macOS 14，系统 Liquid Glass 控件在 macOS 26 起启用。

默认连接目标来自原工作树本机部署配置的非回环 `ALLOWED_ORIGINS`，经 Info.plist 的 `UniDefaultServer` 写入。可在「账户与设置 → 高级设置 → 自定义服务器」覆盖。远端使用 HTTPS 和系统证书校验，本机测试允许数字回环 HTTP。旧连接设置和密码钥匙串服务名继续沿用。

## 0.2.0 范围

- 登录、注册、切换账号，三种外观、玻璃强度、减少透明度和动效。
- 首页、会话大厅、群聊和私聊，服务端确认的文字与图片、Reaction、引用、复制、撤回、按游标加载历史和已读。
- 论坛列表、排序与筛选、详情、纯文本发布、本机单草稿、评论、回复、点赞和收藏。
- 用户主页、简介、Star、私聊；通知、公告、全局搜索；社区工作台近期记录和通知偏好。
- 按服务端角色显示只读管理员概况。审核、账号修改与维护操作待移植。

语音、Uni Call、表情包管理、论坛富文本和内嵌图像、个人资料媒体编辑与完整后台仍由既有客户端提供。GIF 在原生聊天中以静态缩略图呈现。原生用户界面依赖 macOS 的窗体、焦点、文字输入和系统菜单行为。

## 构建与验收

```sh
scripts/build-app.sh
open "dist/Uni Native.app"
swift test --disable-xctest --arch arm64 --scratch-path .build/verification
```

构建脚本可接收新输出目录。预览包使用本地 ad-hoc 签名。真实服务端回归执行 `scripts/verify-local.sh`。它将 Express 和 Socket.IO 源码复制到临时目录，仅监听随机回环端口，以临时 SQLite 和合成账号验证注册、登录、聊天、图片、Reaction、历史、论坛、个人资料、工作台和通知。应在仓库根目录安装锁定依赖，或以 `UNI_NODE_ROOT` 指定匹配依赖的绝对路径。 `UNI_NODE_BIN` 可指定 Node。

`Assets/brand.png` 从原始 `uni-icon.svg` 直接生成。 `scripts/import-web-assets.cjs` 从 Web 的现有 HTML SVG 路径重新生成图标。应用打包时从同一仓库直接取 Sonoma 壁纸。 `UNI_BUILD_CONFIGURATION=debug` 构建的预览可用 `UNI_QA_PAGE` 与 `UNI_QA_ORIGIN` 驱动截图，入口限定回环地址并从 Release 构建中排除。

## 通信兼容性

基线是 5.6.0 提交 `6759d91ccfcee7ada8355348f3dd1b4deb80b382`。客户端使用 Engine.IO 4 / Socket.IO 默认命名空间和 `/socket.io/` WebSocket。登录和注册为 `login` / `register`，短期 HTTP Bearer token 仅存于内存并与连接绑定。服务端关闭连接时会撤销 token。图片使用现有 `POST /api/media` 临时票据，最终发送仍由聊天事件确认。历史大包上限为 32 MiB，依赖服务器支持 WebSocket 升级。

- [Engine.IO 协议](https://socket.io/docs/v4/engine-io-protocol/)
- [Socket.IO 协议](https://socket.io/docs/v4/socket-io-protocol/)
