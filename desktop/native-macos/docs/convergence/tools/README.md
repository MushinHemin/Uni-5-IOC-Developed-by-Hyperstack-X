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
