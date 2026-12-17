# 上游同步状态

上游：`upstream/main`（a82a327）　比对基准：`main`

生成时间：2026-12-17 05:44 UTC

重新生成：`python scripts/upstream_status.py`（需要先 `git fetch upstream`）

## 待合入：0 条

上游没有新提交，本仓库已包含 `upstream/main` 的全部内容。

## 自有差异：590 个文件，+54702 / -23942 行

这些文件相对上游被我们改过，**下一次同步的冲突面就是它们**。

| 文件 | + | − |
| --- | --- | --- |
| `lib/playback_session.dart` | 0 | 2694 |
| `lib/ui/detail/detail_page.dart` | 31 | 2215 |
| `lib/local_store.dart` | 0 | 2201 |
| `lib/core_bridge.dart` | 0 | 1757 |
| `lib/ui/player/television_player_page.dart` | 287 | 1260 |
| `test/follow_list_test.dart` | 707 | 642 |
| `lib/ui/modules/modules_page.dart` | 183 | 1124 |
| `lib/ui/player/landscape_player_page.dart` | 55 | 1209 |
| `lib/ui/player/player_surface.dart` | 92 | 1114 |
| `lib/ui/shell/app_shell.dart` | 33 | 1105 |
| `lib/ui/live/television_live_page.dart` | 1059 | 0 |
| `lib/ui/player/portrait_player_page.dart` | 58 | 789 |
| `lib/webdav_sync_data.dart` | 0 | 822 |
| `native/core/module_catalog_test.go` | 787 | 0 |
| `test/playback_session_test.dart` | 401 | 365 |
| `lib/ui/player/danmaku_overlay.dart` | 81 | 544 |
| `lib/models.dart` | 0 | 605 |
| `android/app/src/main/kotlin/com/{guoapp/ExoPlayerBridge.kt => buliao/player/ExoPlayerHost.kt}` | 76 | 519 |
| `lib/features/player/playback_session_playback.dart` | 593 | 0 |
| `lib/ui/player/landscape_controls.dart` | 592 | 0 |
| `test/webdav_sync_data_test.dart` | 282 | 270 |
| `lib/ui/player/tv_progress.dart` | 551 | 0 |
| `lib/features/storage/local_store_library.dart` | 524 | 0 |
| `lib/ui/player/live_guide.dart` | 515 | 0 |
| `lib/ui/player/portrait_controls.dart` | 509 | 0 |
| `lib/ui/player/player_surface_controls.dart` | 501 | 0 |
| `android/app/src/main/kotlin/com/{guoapp => buliao}/MainActivity.kt` | 227 | 270 |
| `doc/live-epg-design.md` | 496 | 0 |
| `native/core/app_update.go` | 449 | 33 |
| `lib/ui/detail/detail_page_episodes.dart` | 479 | 0 |
| `android/app/src/main/kotlin/com/buliao/NativePlaybackActivity.kt` | 478 | 0 |
| `lib/features/storage/local_store_settings.dart` | 475 | 0 |
| `native/core/module_dynamic_hosts.go` | 0 | 472 |
| `lib/features/sources/search_aggregate.dart` | 469 | 0 |
| `lib/ui/shell/app_shell_rail.dart` | 460 | 0 |
| `lib/ui/search/search_page.dart` | 425 | 33 |
| `lib/features/player/playback_session.dart` | 449 | 0 |
| `lib/features/storage/local_store.dart` | 447 | 0 |
| `lib/ui/player/player_surface_popups.dart` | 442 | 0 |
| `CHANGELOG.md` | 408 | 30 |
| …… 其余 550 个文件省略 | | |

## 上游历史比对

- **已一致**：这条提交改到的文件，本仓库内容与上游改完后完全相同。
- **需核对**：部分文件相同、部分不同，我们改过或只吸收了一部分。
- **未包含**：改到的文件我们全都没有或全都不同，需要逐条看是否值得移植。

> 这是内容比对，不是语义判断。我们的自有提交也会让旧的上游提交显示「需核对」。

### feat（0 已一致 / 0 需核对 / 10 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `cde1a35` | feat(danmaku): 补充红果弹幕新增及常见表情图映射 | 未包含 | 64 | 0/0/0 |
| `b7fcd53` | feat(ui): 手机端新增底栏自定义选项与追剧/历史渐变磨砂顶栏 | 未包含 | 19 | 0/0/0 |
| `f6175eb` | feat(ui): 为液态玻璃底栏加入按压透镜与弹性拖动，优化镜沿折射 | 未包含 | 5 | 0/0/0 |
| `3bf78ba` | feat(danmaku): 新增独立屏蔽开关并改进屏蔽词管理 | 未包含 | 8 | 0/0/0 |
| `5b2a4c7` | feat(ui): refine adaptive navigation, glass dock and playback controls | 未包含 | 38 | 0/0/0 |
| `349cc31` | feat(player,search): 新增按剧跳过片头片尾与按分类搜索支持（#344、#350） | 未包含 | 32 | 0/0/0 |
| `df9da67` | feat(ui): refresh adaptive navigation, themes and page transitions | 未包含 | 41 | 0/0/0 |
| `72cab88` | feat(player): 桌面宽屏按视频比例自动调窗并隐藏竖屏宽屏入口（#341） | 未包含 | 8 | 0/0/0 |
| `fdcd456` | feat(account): 游客自动登录仅在声明 slider 时走滑块验证 | 未包含 | 3 | 0/0/0 |
| `dfad402` | feat: 模块清单新增 coverDecrypt 声明，封面加载器按站源解密加密封面 | 未包含 | 4 | 0/0/0 |

### fix（0 已一致 / 0 需核对 / 9 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `b219cb6` | fix(playback): 补充播放打开失败及 Windows 临时目录和纹理诊断（#360） | 未包含 | 4 | 0/0/0 |
| `6580df5` | fix(ui): 恢复传统底栏布局，调整悬浮底栏尺寸并修复玻璃预览错位 | 未包含 | 8 | 0/0/0 |
| `4f79714` | fix(ui): 修复顶底栏不透明度保存、触控范围与玻璃采样问题 | 未包含 | 7 | 0/0/0 |
| `89177e8` | fix(danmaku): 无屏蔽词时隐藏已屏蔽计数提示并避免无效弹幕重建 | 未包含 | 5 | 0/0/0 |
| `86241ca` | fix(ui): 修复全面屏手势下玻璃底栏收起时被提前截断的问题 | 未包含 | 2 | 0/0/0 |
| `b41e82c` | fix(ui): 修订 PR #352 的字体、默认配色、按压反馈、底栏收起与桌面判定 | 未包含 | 16 | 0/0/0 |
| `2fd4b9f` | fix(network): 备用 DNS 全部查询失败时在报错中保留失败原因（#351） | 未包含 | 2 | 0/0/0 |
| `da987c0` | fix(ui): 修复封面加载与骨架屏切换时的闪烁问题 | 未包含 | 4 | 0/0/0 |
| `5beea2e` | fix(cover): 补上 AES-128-ECB 海报解密，修复黄豆系站源封面空白 | 未包含 | 2 | 0/0/0 |

### perf（0 已一致 / 0 需核对 / 6 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `0ff5102` | perf(webdav): 压缩同步数据，合并播放进度上传并减少重复下载 | 未包含 | 8 | 0/0/0 |
| `0846066` | perf(ui): 优化液态玻璃底栏切换与站源菜单开合流畅度 | 未包含 | 5 | 0/0/0 |
| `139c057` | perf(cover): 优化 AES-128-ECB 封面解密为预初始化密钥与 256B 探针并整合单测（#342） | 未包含 | 3 | 0/0/0 |
| `09683df` | perf(ui): 优化窗口缩放与拖动性能，消除逐像素重建、布局抖动与模糊重算 | 未包含 | 24 | 0/0/0 |
| `528ae30` | perf: 进一步优化全链路性能并修复并发落盘、缓存与播控状态问题 | 未包含 | 62 | 0/0/0 |
| `c682369` | perf: 全面优化启动、浏览、弹幕与播放全链路性能 | 未包含 | 58 | 0/0/0 |

### refactor（0 已一致 / 0 需核对 / 2 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `3408488` | refactor(cover): 将 coverDecrypt 改为 api 2 模块能力并移除核心硬编码密钥（#348） | 未包含 | 7 | 0/0/0 |
| `e8c6928` | refactor(settings): 精简重组设置页分组与文案，并生效自动连播/预加载偏好及修正存储统计 | 未包含 | 19 | 0/0/0 |

### docs（0 已一致 / 0 需核对 / 3 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `a82a327` | docs: 红果弹幕表情已通过实机验证，移除开发快照标记（#361） | 未包含 | 1 | 0/0/0 |
| `2c64148` | docs: 精简 2.0.7+119 更新日志并更新实机验证状态 | 未包含 | 1 | 0/0/0 |
| `e6fecb5` | docs: 同步 coverDecrypt 说明与更新日志 | 未包含 | 2 | 0/0/0 |

### test（0 已一致 / 0 需核对 / 2 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `4090745` | test(danmaku): 分开校验连续表情解析与资源文件名，精简更新日志（#361） | 未包含 | 2 | 0/0/0 |
| `5a81f7b` | test(ui): cover navigation motion, scroll tracking and typography | 未包含 | 5 | 0/0/0 |

### other（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `0ff7b14` | Enable V1 signing for Android app | 未包含 | 1 | 0/0/0 |
