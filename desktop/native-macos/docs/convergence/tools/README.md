# Web / Native 对照采集

Web 采集仅接受与真实本机服务分开的回环端口。需要 Playwright WebKit。通过 `UNI_QA_ORIGIN` 指向现有隔离夹具，使用 `UNI_QA_THEME`、`UNI_QA_WIDTH`、`UNI_QA_HEIGHT` 同步主题和逻辑尺寸。脚本采集实际 GUI、WebM、CSS 计算值和逐帧登录轨迹。

```sh
node capture-web.cjs <output-directory>
swift sample-native-frames.swift <native-window.mov> <output-directory> [start-seconds] [end-seconds] [step-seconds]
python3 compare-evidence.py <manifest.json> <output-directory>
swift check-speech.swift
```

Native 录制只选择隔离应用的独立窗口，由实际输入驱动。采样器从视频读取实际 PTS，并导出窗口帧。对照清单显式给出原始图、行为、对应审计 ID 与两段影片各自的时间。匹配截图使用相同逻辑尺寸，Retina 原图与低分辨率视频帧分别保留。录屏 PTS 不反推渲染呈现帧率。

事后用上一级 `generate.py` 从冻结基准和 `acceptance.json` 生成矩阵及仪表盘。图像差异或相同的参数不能自动通过验收。

## Uni Convergence Studio 1.0

Studio 使用独立 Bundle ID 和编译开关。常规 ARM64 构建排除内部操作驱动和时钟。启动实验前准备同一份独立 Uni 测试数据、仅供夹具使用的账号和带本机录制权限的桌面会话。测试工具拒绝真实服务端口 3200。Web 使用 Playwright WebKit，Native 将事件发送到自己的 AppKit 测试窗口，并按该窗口的 ID 采集画面。不要将真实账号、数据库或采集原件加入提交。

以下命令从仓库根目录运行。用环境变量 `UNI_STUDIO_ACCOUNT` 和 `UNI_STUDIO_PASSWORD` 向两个驱动提供同一个夹具账号。当前脚本使用 Aurora 固定测试群和消息。可选的 `UNI_QA_WIDTH`、`UNI_QA_HEIGHT` 和 `UNI_QA_THEME` 默认分别为 1180、740 和 light。已有独立 Playwright 安装时，可通过 `UNI_PLAYWRIGHT_MODULE` 指定其模块位置。

```sh
UNI_BUILD_CONVERGENCE_STUDIO=1 desktop/native-macos/scripts/build-app.sh /tmp/uni-studio-app
export UNI_STUDIO_ORIGIN=http://127.0.0.1:59487
tool=desktop/native-macos/docs/convergence/tools
node "$tool/studio.cjs" '/tmp/uni-studio-app/Uni Native.app' /tmp/uni-studio-run
mkdir -p /tmp/uni-studio-decoded/web
ffmpeg -hide_banner -nostdin -i /tmp/uni-studio-run/web/web.webm -vf 'scale=590:370:force_original_aspect_ratio=decrease' -vsync 0 -frame_pts 1 /tmp/uni-studio-decoded/web/frame-%06d.png 2>/tmp/uni-studio-decoded/web/decode.log
swift "$tool/sample-native-frames.swift" /tmp/uni-studio-run/native/native.mov /tmp/uni-studio-decoded/native all
python3 "$tool/analyze-studio.py" /tmp/uni-studio-run /tmp/uni-studio-decoded /tmp/uni-studio-evidence
python3 desktop/native-macos/docs/convergence/generate.py /tmp/uni-studio-ledger
```

Python 分析需要 Pillow。Optical clock 以每端输入事件的单调时钟为零点，按 4 ms 量化。录像的呈现时间戳另存。Web 文件名按解码器输出时基换算，Native 使用 AVFoundation 读取的呈现时间戳。证据索引记录缺失输入、有效采样点和可识别时钟间隔。间隔反映采集误差和时钟更新间隔，无法单独确定合成器掉帧。Web 曲线来自计算后的 CSS。Native 曲线来自实际视图的动画参数。图像序列仅为采集画面，材质、轨迹及中断行为还需要对照审阅。测试编号与原矩阵关联，分析器不会改变验收状态。Batch 03 最终版本的端到端采集和分析标为 Not Tested。
