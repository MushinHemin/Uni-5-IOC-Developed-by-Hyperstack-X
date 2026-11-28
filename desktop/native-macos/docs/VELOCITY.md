# Uni Native 0.6.0 Velocity

## 并发和渲染

- `ChatWireDecoder` 在每条 Socket.IO 连接的专用 actor 上，直接将聊天、房间和分页事件解成有类型的值。接收方保持 Wire 顺序，并在提交前检查连接是否已停止。其他事件沿用通用解析，兼容非标准格式的旧响应。服务端会话权限和分页游标契约保持原样。
- `UniMessageCore` 的绝对槽位索引使已载入消息按 ID 定位、去重、更新和 Reaction 查找无需扫描整个列表。分页前缀使用局部索引，UI 仍然使用原有顺序数组，保留历史滚动和 SwiftUI 差异更新。引用正文的匹配移到点击时执行，歧义有明确反馈。索引和消息在退出、切换房间时释放，完整文本搜索继续走已授权的服务端。
- `UniCacheCore` 根据像素密度使用 ImageIO 降采样。头像、聊天缩略图和同源贴纸在有界内存集合复用。按服务地址和账号分区，私聊原图和头像字节不进入磁盘缓存。可公开的帖子插图可缓存到 32 MiB 上限的账户子目录，24 小时后重验，写入路径名称由摘要确定。退出分区清理旧缓存，内存压力事件清除可重建内存。原图查看在 actor 上解码，导出仍保留原字节。
- Glass Engine 2.0 将 Metal Shader 编译和 sRGB 位图生成移出主线程，分窗口共享一次准备结果。Core Graphics 直接写入供纹理上传的 CPU 缓冲区，避免再复制全幅图。SwiftUI 首次绘制可先显示壁纸和备用材质，Metal 就绪后切换到原光学材质。默认 Balanced 在正常电量使用旧默认的全分辨率与采样核。Ultra 增加外环采样，Eco 降低采样成本，Classic 关闭光学。系统低电量只在配置允许时临时切换。
- Motion Engine 2.0 将当前产品动画与帧回调观测分开。可暂停和销毁的 AppKit display link 仅用于启用的诊断或明确启动的短时采样。回调间隔衡量调度，GPU command buffer 计时仅衡量对应帧的 GPU 工作。系统刷新率和回调速度都不能单独证明实际呈现帧率。
- Uni Audio Core 1.1 和 Uni Call 将实时录音波形、播放进度和 RTC 样本拆到独立的可观察对象。统计只驱动对应控件，通话仍使用同一设备和信令。非活动应用的 RTC 统计轮询间隔提高到 1.8 秒，媒体处理和状态恢复仍正常运行。

## Performance Studio

进入设置的高级设置打开性能诊断工作台。启用后才以约一秒间隔采集本进程 CPU、物理 footprint、显示回调分位数、活动 Metal 提交、分区缓存、网络状态和重连。界面关闭后停止采样。报告不含账号、密码、会话内容、远端 SDP 或 TURN 凭据。诊断可导出、清理当前账号图片缓存以及恢复默认外观性能配置。

## 复现

普通 Release 可通过 `desktop/native-macos/scripts/build-app.sh <新目录>` 构建。默认输出本机 ad-hoc 签名包。正式签名时用 `UNI_CODESIGN_IDENTITY` 指定有效签名身份，应用与 WebRTC 框架共用签名身份。最低部署目标 macOS 14。

短时回归使用 `verify-local.sh`，其隔离服务器依赖现有仓库的 Express 代码和 Node 依赖。设置 `UNI_PLAYWRIGHT_MODULE`、`UNI_BROWSER_EXECUTABLE` 追加真实 Web 与原生之间的合成音频测试。测试不启用物理音视频设备。

短时应用负载使用 `UNI_BUILD_BENCHMARK=1` 的隔离包，`aurora-native-run.py` 必须传入数字环回地址与明确时长。Web 与 Electron 对照用 `aurora-web-bench.cjs`。原始样本、启动测量工具与消息索引微基准随交付另附。

独立稳定性脚本入口如下，由操作者主动选择时长。它创建合成服务、启动诊断包、采样进程并在达到截止条件后退出。Ctrl+C 会停止本次脚本建立的子进程并清理临时服务。正式 Release 不含负载入口。

```bash
UNI_BUILD_BENCHMARK=1 desktop/native-macos/scripts/build-app.sh /path/to/new/bench
UNI_NODE_ROOT=/path/to/node-dependencies desktop/native-macos/scripts/velocity-stability.sh 30m \
  '/path/to/new/bench/Uni Native.app' /path/to/new/results
```

时长选项为 `30m`、`2h` 和 `8h`。本轮只运行短时回归和短时采样，长时测试未启动。
