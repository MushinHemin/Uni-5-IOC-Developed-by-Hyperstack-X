# Uni Native 0.5.0 Resonance

## 原生通话架构

`UniCallNative` 使用 LiveKit 发行的原生 libwebrtc 动态框架，固定版本 `144.7559.15`，下载后校验 SHA-256。客户端的窗体和媒体控件由 SwiftUI、AppKit、AVFoundation 及 SDK 的原生音频设备模块实现。框架的构建许可文件随应用分发。 [上游原生框架和包清单](https://github.com/livekit/webrtc-xcframework/tree/144.7559.15)

- `ChatSession` 延用已鉴权的 Socket.IO 会话，使用独立的、有超时的 ACK 请求。登录返回的 `features.uniCall` 控制入口。账号、socket、设备声明和端点归属遵循服务端验证。
- `UniCallController` 处理外呼、来电、接听、拒绝、结束、同步和恢复。由现有服务端 `id / revision / round` 判断当前状态，较旧的状态或 candidate 不得影响当前轮次。来电显示本身不启用麦克风。启动和接听先经过用户主动操作与系统权限检查。
- `VoicePeer` 使用 Unified Plan，每轮只创建一条音频轨。SDP 经本地或远端 description 安装后再进行后续协商，ICE 在相应轮次排队。双端都报告媒体连接后，服务端才将状态设为 `connected`。设备及候选等诊断不输出完整 SDP、地址、TURN 凭据或恢复密钥。
- 断链时释放旧媒体实例，随后在原账号重认证后持 **内存中的** resume key 恢复。服务端断线宽限 18 秒，最多两次 ICE 恢复。挂断清理流、轨道、事件、计时器和在途请求。通话结果由现有服务端广播并写入私聊历史。
- 主窗浮层与独立通话窗口共用同一个 `ChatSession`、通话控制器和音频会话。关闭独立窗口不调用挂断，也不关闭 Socket.IO。音量波纹来自 RTC 实际采样，网络延迟只在统计报告返回时显示。

## 现有协议的边界

| 事件 | 实际规则 |
|---|---|
| `uni-call:start` | `targetId + requestId`。同设备、同请求号可安全重试。单账号存在忙锁，离线和忙线有各自结果。 |
| `accept / decline / end` | 接听设备独占。其余来电设备收到 answered-elsewhere。跨账号操作由服务端拒绝。 |
| `state / sync / resume` | 广播含状态版号、协商轮、服务端时间、超时和暂停标志。恢复键只发给参与设备，恢复时核对同一身份。 |
| `ice-config / signal` | 返回配置和短时 TURN 凭据。仅当前轮允许交换信令，候选只允许单条媒体索引 0。 |
| `connected / retry` | 双端各自报告。重协商轮由 Express 所有，超时和等待受限。 |

`lib/uni-call.js` 的 `audioSdp` 校验仅接受一条 `m=audio`，会拒绝视频、屏幕共享和数据通道描述。后续可增加版本化能力协商，由双方明确共同支持 `audio/video/screen` 后才扩展受限 SDP 媒体段和 ICE MID。老端继续走音频协议。多人通话需要独立的拓扑、带宽、授权和审计设计。本版仅复用已有服务端协议。

公网 TURN 要与信令部署分开。现有 HTTP 隧道负责 HTTPS 和 Socket.IO。部署机负责发布 `UNI_CALL_STUN_URLS`、`UNI_CALL_TURN_URLS`、`UNI_CALL_ICE_POLICY` 等配置，TURN 凭据由服务端签发。公网验证须看到候选对实际选择 relay 并在两端收到媒体，不能以配置文件或生成候选代替验证。 [本仓库 TURN 指南](../../../docs/UNI-CALL-TURN-DEPLOYMENT.md)

## 音频消息与权限

`UniAudioCore` 保留服务器接受的 AAC/M4A `audio/mp4`，与之前的 3 MB 和 120 秒业务边界匹配。采样录音时长及 AVAudioRecorder 实际电平，提供暂停、恢复、取消、试听，支持 AVAudioPlayer 进度拖动和 0.75–2 倍速。取消和结束清理录音临时文件。遇到录音设备中断会结束该段并提示，自动跨设备续录尚未实现。

通话设备列表及切换调用 SDK 的真实输入输出设备 API。物理设备切换、蓝牙切换、硬件 DSP 能力与实际 AEC、NS、AGC 生效均需授权后的单独验收。Native 与 Web 合成媒体互通证明 RTP 收发及音频解码路径，测试不启用物理麦克风、摄像头、扬声器或屏幕采集。

## Classic 资产与引擎

视觉依据为用户本机 `Uni5-Early-Archive/public/index.html`，源文件 SHA-256 为 `92863eca282a7217fe89f34310ee6051f5a2c98059976bbcf85dd90187298d9e`。从原 CSS 取白色面板、青绿 `#087f8c`、浅绿发送气泡、奶黄接收气泡、8 点圆角、280 点侧栏，以及原 HTML 的文字 B 标识。截图使用独立运行的归档副本，只向临时目录写入合成账号和消息。现代业务状态不随视觉模式变更。

将偏好设置中的玻璃滑杆拖到最左端，连续点击「透明」五次后出现「时光机」。Classic 中始终可从同一面板返回 Napa Valley。行为与启用状态分开存储，切换不修改账号、Keychain、主题偏好或历史。

Glass Engine 1.2 继续以共用 Metal 流水线和壁纸纹理渲染。被完全遮挡的窗口不提交玻璃绘制，重新可见时补画待处理更新。Motion Engine 1.2 增加遵从减少动态效果的可中断通话弹簧和不对称进出场过渡。动态视频背景、120 Hz 帧时采样及跨窗口性能回归仍待完成。

## 本机签名与复现

```bash
desktop/native-macos/scripts/build-app.sh /path/to/new/output
UNI_NODE_ROOT=/path/to/dependencies desktop/native-macos/scripts/verify-local.sh
```

构建脚本可使用校验一致的 `UNI_WEBRTC_ARCHIVE`。应用的动态依赖明确指向包内框架。若有有效签名身份，通过 `UNI_CODESIGN_IDENTITY` 为应用和框架使用同一身份并开启 Hardened Runtime。当前本机验收使用 ad-hoc 签名，Developer ID 与公证待完成。

将 `UNI_PLAYWRIGHT_MODULE` 和 `UNI_BROWSER_EXECUTABLE` 指向本机可用的 Playwright 和浏览器即可启用真实 Web 对照试验。浏览器只在测试中运行，Native 产品和 Release 包不包含它。正常测试脚本中的 Express 和浏览器仅访问数字环回地址。需要外部网络的能力另行验收。
