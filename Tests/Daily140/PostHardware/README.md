# 实机对照工具

只读取明确指定的本地文件，输出到终端。不启动游戏，不录制、不联网、不安装工具或服务，也不改系统设置。需要 Python 3.10 或更高版，检查录屏时另需 PATH 中有 ffprobe 和 ffmpeg。脚本不随系统安装。

## 比较两次测试

在两套系统上用相同的游戏版本、驱动、存档、路线、2560×1440 画质、刷新率、帧率上限及垂直同步设置。先预热，再各做三次同样时长的采集。插帧建议关闭，录屏开与关分开对照。300 Hz 每次刷新约 3.33 ms，帧时间能帮助定位短暂卡顿。

把 [PresentMon 的逐帧 CSV](https://github.com/GameTechDev/PresentMon/blob/main/README-ConsoleApplication.md) 保存在本地。在项目根目录运行下例，替换文件名和程序名。

~~~powershell
python -B -X utf8 Tests\Daily140\PostHardware\postcheck.py frames --app Game.exe .\原版.csv .\日常版.csv
~~~

每个文件按进程名、进程 ID、交换链分别列出。优先读取 `MsBetweenPresents`，其次是 [FrameTime](https://github.com/GameTechDev/PresentMon/blob/main/README-CaptureApplication.md)、`MsBetweenAppStart`，仅有 CPU 忙碌及等待列时用两者之和估算 CPU 帧时间。请对照同一 `metric` 和游戏主画面交换链，可用 `--metric MsBetweenPresents` 固定口径。提交帧率、CPU 帧率和显示器实际更新帧率含义不同。缺少交换链或进程 ID 列时用横线标记，此时须保证 CSV 本身只包含一条目标数据流。

- `avg_fps` 等于 1000 除以平均帧时间（毫秒）。`low_1pct_fps` 等于 1000 除以最慢 1% 帧时间的均值，样本数向上取整，不足 100 个有效间隔留空。P50、P95、P99 用最近秩，单位为毫秒。
- 跳过空值、非正值及非有限值，保留真实卡顿。多种帧类型混在一起时不给出合并成绩。
- 仅当 CSV 中已有有效延迟事件时才列出原始列名、数量、中位数与 P95。缺失不当作 0，软件事件不代表光电设备实测的端到端输入延迟。

## 检查录屏

~~~powershell
python -B -X utf8 Tests\Daily140\PostHardware\postcheck.py audio .\测试录屏.mp4
~~~

仅使用有权检查的本地录屏。按音轨完整解码，用 [FFmpeg astats](https://ffmpeg.org/ffmpeg-filters.html#astats-1) 读样本数、峰值和均方根电平。`decoded_seconds` 是每轨解码样本数除以采样率，可能与容器时长略有差异。峰值为负无穷才判为全程数字静音，峰值不高于 −60 dBFS 另列极低电平。偶尔有声仍需试听，脚本无法判断游戏声、麦克风分轨和音画同步是否正确。

## 工具自检

`python -B -X utf8 Tests\Daily140\PostHardware\check_synthetic.py` 只使用临时生成的 CSV、空白画面、静音和噪声，检查分组、长帧、异常值、音轨数量及静音。自检结果不能用于评判任何系统性能。
