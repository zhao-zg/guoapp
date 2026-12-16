# 播放性能观测

播放链路只记录脱敏的数值性能事件，不包含标题、URL、Cookie 或账号信息；无痕模式下不写入诊断日志。数据写入现有 `logs/app.log`，在日志页分别显示为 `[Video] perf ...`（Dart 播放会话）和 `[Perf] ...`（原生解析、预加载、模块调用、流代理）。

## 事件字段

Dart 会话汇总（`video.decoder`，`reason=dispose|pause|switch|completed`）：

- `resolve_ms`：加载器解析媒体耗时，`open_ms`：播放器打开耗时，`ttff_ms`：打开到首个有效播放位置
- `seek_n`、`seek_avg_ms`、`seek_max_ms`：seek 次数、平均与最大完成耗时（位置接近目标或 5 秒超时）
- `switch_ms`：切集后重新打开耗时，`stall_n`、`stall_ms`：缓冲卡顿次数与总时长
- `preload_hit`：命中本机预加载缓冲的次数，`ticks`：位置回调次数
- `progress_consumers`：当前 ExoPlayer 进度消费订阅数
- `store_writes`、`store_write_ms`、`store_flush`：会话期间本地队列写入次数、累计写耗时和显式 flush 次数
- `session_ms`：会话持续时长，`rss_mb`：记录时的进程常驻内存

原生事件（`playback.perf`）：

- `phase=resolve`：`strategy=local|provider`、`ms`、`status`
- `phase=preload`：`ms`、`bytes`、`local`、`status`
- `phase=module`：`function`、`acquire_ms`、`invoke_ms`、`fetch_count`、`fetch_ms`、`status`
- `phase=stream`：`kind=segment`、`ms`、`bytes`
- `phase=stream_summary`：`reason`、`segment_requests`、`cache_hits`、`cache_misses`、`readahead_req`、`readahead_bytes`、`preload_req`、`preload_bytes`、`upstream_req`、`upstream_ttfb_ms`、`upstream_ttfb_max_ms`

## 采集与对比

1. 真机冷启动应用，进入播放页播放一集，等待 10 秒，执行一次 seek，再切换下一集并播放 10 秒，最后暂停或退出播放页。
2. 取回应用日志目录下的 `logs/app.log`（可能同时存在 `app.log.1`），或从日志页复制文本。
3. 运行统计脚本：

```bash
python scripts/playback_report.py <路径>/app.log <路径>/app.log.1
```

脚本按 `[Video] perf` 和 `[Perf]` 事件分组，输出每个字段的样本数、P50、P90、最大值和平均值；`--json` 可输出机器可读结果。

## 基线方法

性能优化前后在相同设备、同一站源、同一清晰度、同一网络条件下各采集至少 5 次，比较 P50/P90。回归判断以 `ttff_ms`、`seek_avg_ms`、`switch_ms`、`stall_ms` 不劣化（允许 5% 波动）为底线，同时观察 `progress_consumers` 应保持为单实例、`store_flush` 只出现在暂停、切集或会话结束边界。

当前埋点与统计脚本尚未在真机完成实机验证，属于开发快照；验证后记录基线数据并补充结论。

## 当前实现与取舍

- 播放器进度与状态流统一由 `PlaybackTimeline` 订阅，UI 进度默认 250ms 合并，播放会话内预加载按 1 秒采样，后台媒体控制最多每秒同步一次；Android ExoPlayer 进度消费者全局只保留一个。
- 观看进度等非关键历史写入按文件合并并跳过相同快照，关键设置仍立即落盘；应用暂停、分离、退出、档案切换和 WebDAV 同步前等待 `flush()`。
- Goja 模块预热在所有调用完成后按需补一个空闲实例，仅在站源仍激活且非无痕时生效，受 4 实例上限约束；调用失败或实例创建失败不会预热，空闲实例不满足可用条件时直接丢弃。
- 流代理保持现有缓冲/预读参数，补充 `phase=stream_summary` 记录会话的分片命中与失配、预读/预加载请求与字节数、上游请求数和 TTFB，供实机基线判断是否调参。
- Android 弹幕绘制合并每帧画布缩放、复用目标矩形并按可见窗口回收离屏位图；仍保留 24 条同屏上限与原有样式、速度行为，未改视觉算法；无收益时保留现状。
- 输出架构仍按 `doc/playback-output-architecture.md` 的 S1–S4 实机验证门执行；B 方案 `PassthroughAudioRenderer` 在 S2/S3 通过前保持延后，默认 PCM 路径不变。

## 实机验证清单

- 至少覆盖低端 Android、常用 Android 与 Windows 桌面；记录设备型号、系统版本、站源、清晰度与网络环境。
- 每台设备按“采集与对比”步骤录满 5 次，检查 `progress_consumers` 保持 1、`store_flush` 只出现在暂停/切集/结束边界，以及 30 分钟播放后 `rss_mb` 增长不超过 10%。
- Android TV/盒子另按输出架构文档验证 S1–S4（DV 解码器、HDMI 功放直通、无 HDMI 的 `AudioCapabilities` 报告、强制 DV 降级看门狗），未通过前不启用直通渲染器。
