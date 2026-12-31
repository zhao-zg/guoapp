# 上游同步状态

上游：`upstream/main`（6f05a83）　比对基准：`main`

生成时间：2026-12-31 03:12 UTC

重新生成：`python scripts/upstream_status.py`（需要先 `git fetch upstream`）

## 待合入：0 条

上游没有新提交，本仓库已包含 `upstream/main` 的全部内容。

## 自有差异：659 个文件，+62705 / -28763 行

这些文件相对上游被我们改过，**下一次同步的冲突面就是它们**。

| 文件 | + | − |
| --- | --- | --- |
| `lib/ui/detail/desktop_detail.dart` | 55 | 3007 |
| `lib/playback_session.dart` | 0 | 3029 |
| `lib/local_store.dart` | 0 | 2386 |
| `lib/ui/detail/detail_page.dart` | 61 | 1802 |
| `lib/core_bridge.dart` | 0 | 1854 |
| `lib/ui/search/search_page.dart` | 779 | 834 |
| `lib/ui/player/television_player_page.dart` | 288 | 1273 |
| `lib/ui/player/player_surface.dart` | 142 | 1316 |
| `test/follow_list_test.dart` | 708 | 646 |
| `lib/ui/modules/modules_page.dart` | 181 | 1132 |
| `lib/ui/player/landscape_player_page.dart` | 50 | 1210 |
| `lib/ui/shell/app_shell.dart` | 42 | 1144 |
| `lib/ui/live/television_live_page.dart` | 1059 | 0 |
| `lib/ui/shell/app_shell_rail.dart` | 979 | 0 |
| `lib/ui/player/portrait_player_page.dart` | 53 | 801 |
| `lib/webdav_sync_data.dart` | 0 | 822 |
| `native/core/module_catalog_test.go` | 787 | 0 |
| `lib/ui/reader/comic_reader_page.dart` | 756 | 0 |
| `test/playback_session_test.dart` | 390 | 354 |
| `lib/models.dart` | 0 | 672 |
| `android/app/src/main/kotlin/com/{guoapp/ExoPlayerBridge.kt => buliao/player/ExoPlayerHost.kt}` | 85 | 570 |
| `lib/ui/player/danmaku_overlay.dart` | 81 | 540 |
| `lib/features/player/playback_session_playback.dart` | 593 | 0 |
| `lib/ui/player/landscape_controls.dart` | 574 | 0 |
| `test/webdav_sync_data_test.dart` | 282 | 270 |
| `lib/ui/player/tv_progress.dart` | 551 | 0 |
| `lib/features/storage/local_store.dart` | 534 | 0 |
| `lib/features/storage/local_store_library.dart` | 524 | 0 |
| `native/core/app_update_test.go` | 508 | 9 |
| `lib/ui/player/live_guide.dart` | 515 | 0 |
| `lib/features/sources/search_aggregate.dart` | 513 | 0 |
| `lib/ui/detail/desktop_detail_hero.dart` | 503 | 0 |
| `lib/ui/player/player_surface_controls.dart` | 497 | 0 |
| `doc/live-epg-design.md` | 496 | 0 |
| `native/core/app_update_query.go` | 495 | 0 |
| `lib/ui/player/portrait_controls.dart` | 491 | 0 |
| `android/app/src/main/kotlin/com/buliao/NativePlaybackActivity.kt` | 478 | 0 |
| `lib/ui/player/audio_player_page.dart` | 15 | 458 |
| `native/core/module_dynamic_hosts.go` | 0 | 472 |
| `scripts/architecture_baseline.json` | 465 | 0 |
| …… 其余 619 个文件省略 | | |

## 上游历史比对

- **已一致**：这条提交改到的文件，本仓库内容与上游改完后完全相同。
- **需核对**：部分文件相同、部分不同，我们改过或只吸收了一部分。
- **未包含**：改到的文件我们全都没有或全都不同，需要逐条看是否值得移植。

> 这是内容比对，不是语义判断。我们的自有提交也会让旧的上游提交显示「需核对」。

### feat（0 已一致 / 0 需核对 / 16 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `6f05a83` | feat(player): Windows 播放器和迷你窗口支持调节窗口不透明度（#357） | 未包含 | 6 | 0/0/0 |
| `f37722b` | feat(modules): 支持订阅第三方模块仓库、镜像回退和按来源更新恢复（#364） | 未包含 | 40 | 0/0/0 |
| `4579cd6` | feat(player): 竖屏播放支持两侧滑动调节亮度和音量，中间滑动切集（#377） | 未包含 | 5 | 0/0/0 |
| `4975a50` | feat(desktop): 支持用老板键恢复窗口时自动继续播放（#390） | 未包含 | 10 | 0/0/0 |
| `0bb319b` | feat(windows): 将普通窗口最小尺寸调整为 720 × 480（#391） | 未包含 | 4 | 0/0/0 |
| `d387f1e` | feat(playback): 支持全平台视频磁盘缓存和容量设置，减少回看与拖动时的重复下载（#393） | 未包含 | 22 | 0/0/0 |
| `524ada3` | feat(desktop): 支持在外观设置中调整视频卡片大小（#383） | 未包含 | 9 | 0/0/0 |
| `4bdff28` | feat(catalog): 支持站源二级分类，保留分页和滚动位置并更新开发文档与示例（#385） | 未包含 | 13 | 0/0/0 |
| `f52e43e` | feat(diagnostics): 统一多端应用日志，支持异常退出诊断与诊断包导出（#387） | 未包含 | 64 | 0/0/0 |
| `9160519` | feat(android): 在外观设置中支持调整界面缩放（#375） | 未包含 | 6 | 0/0/0 |
| `e84329d` | feat(hls): 支持站源模块声明 PNG 包装的清单与分片处理规则（#366、#378） | 未包含 | 16 | 0/0/0 |
| `c5d8c15` | feat(ui): 补齐手机和平板模式下二级页面的打开与返回动画 | 未包含 | 5 | 0/0/0 |
| `2a016f5` | feat(pad): 设置页宽窗双列、窄窗单列 | 未包含 | 2 | 0/0/0 |
| `8d30b6e` | feat(pad): 设置页采用单栏并保留导航，模块卡片自适应分列 | 未包含 | 5 | 0/0/0 |
| `84e6a80` | feat(ui): 补齐页面动效，优化列表增删补位与 TV 焦点接续 | 未包含 | 24 | 0/0/0 |
| `de5e7f9` | feat(ui): 统一各端导航与播放器动效，适配 Windows 系统动画设置 | 未包含 | 20 | 0/0/0 |

### fix（0 已一致 / 0 需核对 / 21 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `f5e8b2c` | fix(playback): 复用红果切集换线路后的已验证缓存，减少无 ETag 时的重复读取（#393） | 未包含 | 4 | 0/0/0 |
| `ea8dbbe` | fix(webdav): 兼容坚果云裸 ETag，处理同步时的 409 和 412 冲突（#394） | 未包含 | 7 | 0/0/0 |
| `527978d` | fix(webdav): 兼容部分网盘同步时返回的 HTTP 409，保留条件写入保护（#394） | 未包含 | 3 | 0/0/0 |
| `92f5b0f` | fix(android): 改用支持主动取消请求的 OkHttp 播放数据源，规避系统 Cronet 闪退（#387） | 未包含 | 6 | 0/0/0 |
| `24b052b` | fix(playback): 优化 ExoPlayer 连播预加载复用和队列切集起播恢复（#379） | 未包含 | 5 | 0/0/0 |
| `6ed6c99` | fix(player): 支持 Windows 竖屏比例调窗，优化桌面小窗控件布局与自动隐藏（#388、#389） | 未包含 | 11 | 0/0/0 |
| `f60b1b6` | fix(network): 改善多端切网恢复和双栈 DNS 回退，避免请求重复提交（#386） | 未包含 | 29 | 0/0/0 |
| `dd63e40` | fix(android): 改善车机列表拖动和平板播放手势，增加持续刷新选项（#376） | 未包含 | 9 | 0/0/0 |
| `750ca62` | fix(i18n): 统一各平台界面与弹幕字体并补全英文翻译（#358） | 未包含 | 39 | 0/0/0 |
| `626fad5` | fix(network): 及时同步 Android 系统代理并在备用地址连接失败后重试原始域名（#363） | 未包含 | 9 | 0/0/0 |
| `5d449b2` | fix(modules): 为内置站源云更新增加失败重试、重装复查和手动检查（#369） | 未包含 | 13 | 0/0/0 |
| `4b204cd` | fix(desktop): 设置窗口响应纯黑开关并突出主题色选中态（#384） | 未包含 | 4 | 0/0/0 |
| `e6a8d2c` | fix(playback): 丢弃失效的预开结果并在切集未起播时刷新地址（#368） | 未包含 | 5 | 0/0/0 |
| `f064493` | fix(webdav): 保护同步中断时的云端文件并在桌面退出时等待同步（#372） | 未包含 | 7 | 0/0/0 |
| `96041b0` | fix(search): 保留详情标签，区分标点并补查同站源分类缓存（#362） | 未包含 | 9 | 0/0/0 |
| `ddadf1c` | fix(desktop): 恢复浏览页键盘滚动并避免鼠标误触追剧（#373） | 未包含 | 8 | 0/0/0 |
| `84d86e0` | fix(explore): 隔离分类预加载请求并保留推荐页加载 | 未包含 | 3 | 0/0/0 |
| `9840142` | fix(ui): 分类顶栏高亮与居中滚动同步跟随页面滑动 | 未包含 | 2 | 0/0/0 |
| `219c320` | fix(pad): 统一下载页头与模块页样式，下载和合并任务宽窗双列显示 | 未包含 | 2 | 0/0/0 |
| `1bce068` | fix(ui): 统一各端控件、播放器和焦点框的超椭圆圆角 | 未包含 | 63 | 0/0/0 |
| `92a10e4` | fix(ui): 切换界面模式时重载应用界面并返回首页 | 未包含 | 2 | 0/0/0 |

### perf（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `e7b3c48` | perf: 优化 Android 起播与切集、剧库缓存和本地数据读写 | 未包含 | 84 | 0/0/0 |

### docs（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `046a98b` | docs(changelog): 合并 2.0.7 已验证的 UI 更新说明 | 未包含 | 1 | 0/0/0 |
