# 上游同步状态

上游：`upstream/main`（349cc31）　比对基准：`main`

生成时间：2026-12-14 16:25 UTC

重新生成：`python scripts/upstream_status.py`（需要先 `git fetch upstream`）

## 待合入：0 条

上游没有新提交，本仓库已包含 `upstream/main` 的全部内容。

## 自有差异：171 个文件，+21338 / -1797 行

这些文件相对上游被我们改过，**下一次同步的冲突面就是它们**。

| 文件 | + | − |
| --- | --- | --- |
| `lib/ui/live/television_live_page.dart` | 1059 | 0 |
| `android/app/src/main/kotlin/com/buliao/ExoPlayerBridge.kt` | 50 | 975 |
| `android/app/src/main/kotlin/com/buliao/player/ExoPlayerHost.kt` | 978 | 0 |
| `native/core/provider_cms.go` | 909 | 0 |
| `lib/ui/player/television_player_page.dart` | 692 | 109 |
| `native/core/subscription.go` | 742 | 0 |
| `lib/ui/player/live_guide.dart` | 515 | 0 |
| `doc/live-epg-design.md` | 497 | 0 |
| `android/app/src/main/kotlin/com/buliao/NativePlaybackActivity.kt` | 478 | 0 |
| `lib/search_aggregate.dart` | 463 | 0 |
| `lib/ui/search/search_page.dart` | 414 | 29 |
| `lib/ui/settings/subscription_page.dart` | 420 | 0 |
| `native/core/subscription_test.go` | 416 | 0 |
| `native/core/app_stream_buffer_test.go` | 415 | 0 |
| `lib/ui/modules/first_run_modules.dart` | 375 | 0 |
| `test/live_switch_test.dart` | 356 | 0 |
| `android/app/src/main/kotlin/com/buliao/DanmakuOverlayView.kt` | 347 | 0 |
| `lib/ui/widgets/television_panel.dart` | 346 | 0 |
| `test/live_catalog_test.dart` | 343 | 0 |
| `lib/ui/live/live_page.dart` | 341 | 0 |
| `lib/ui/live/live_catalog.dart` | 338 | 0 |
| `native/core/app_stream_buffer.go` | 315 | 0 |
| `native/core/web_verify.go` | 298 | 0 |
| `android/app/src/main/kotlin/com/buliao/MainActivity.kt` | 263 | 33 |
| `scripts/upstream_status.py` | 293 | 0 |
| `doc/playback-output-architecture.md` | 275 | 0 |
| `native/core/app_live.go` | 252 | 0 |
| `lib/ui/widgets/source_picker.dart` | 248 | 0 |
| `test/search_aggregate_test.dart` | 246 | 0 |
| `native/core/provider_cms_test.go` | 243 | 0 |
| `CHANGELOG.md` | 225 | 6 |
| `lib/core_bridge.dart` | 220 | 2 |
| `lib/ui/player/player_surface.dart` | 207 | 15 |
| `lib/models.dart` | 209 | 4 |
| `lib/playback_session.dart` | 207 | 4 |
| `lib/app_language_en.dart` | 178 | 32 |
| `lib/ui/users/user_editor.dart` | 174 | 32 |
| `native/core/app_live_test.go` | 206 | 0 |
| `native/core/app_update.go` | 199 | 6 |
| `lib/ui/widgets/cover_image.dart` | 142 | 62 |
| …… 其余 131 个文件省略 | | |

## 上游历史比对

- **已一致**：这条提交改到的文件，本仓库内容与上游改完后完全相同。
- **需核对**：部分文件相同、部分不同，我们改过或只吸收了一部分。
- **未包含**：改到的文件我们全都没有或全都不同，需要逐条看是否值得移植。

> 这是内容比对，不是语义判断。我们的自有提交也会让旧的上游提交显示「需核对」。

### feat（0 已一致 / 0 需核对 / 11 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `349cc31` | feat(player,search): 新增按剧跳过片头片尾与按分类搜索支持（#344、#350） | 未包含 | 32 | 0/0/0 |
| `df9da67` | feat(ui): refresh adaptive navigation, themes and page transitions | 未包含 | 41 | 0/0/0 |
| `72cab88` | feat(player): 桌面宽屏按视频比例自动调窗并隐藏竖屏宽屏入口（#341） | 未包含 | 8 | 0/0/0 |
| `fdcd456` | feat(account): 游客自动登录仅在声明 slider 时走滑块验证 | 未包含 | 3 | 0/0/0 |
| `dfad402` | feat: 模块清单新增 coverDecrypt 声明，封面加载器按站源解密加密封面 | 未包含 | 4 | 0/0/0 |
| `7cbad19` | feat(player): 播放控件新增弹幕设置入口（#338） | 未包含 | 8 | 0/0/0 |
| `ed104a3` | feat(module): 新增模块 API v2 双档动态域名与全版本重定向校验 | 未包含 | 22 | 0/0/0 |
| `46d525f` | feat(player): 新增退出播放页后继续播放开关与主界面迷你控制条（#329） | 未包含 | 17 | 0/0/0 |
| `2dec26a` | feat(player): 本地已下载剧集切集复用预加载与无缝续播队列（#323） | 未包含 | 3 | 0/0/0 |
| `6e7ee56` | feat(users): 取消多用户前置管理员密码限制并允许按需设密 | 未包含 | 6 | 0/0/0 |
| `9cde6e2` | feat(privacy): 新增用户级无痕浏览模式并阻止数据与缓存落盘（#311） | 未包含 | 34 | 0/0/0 |

### fix（0 已一致 / 0 需核对 / 11 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `b41e82c` | fix(ui): 修订 PR #352 的字体、默认配色、按压反馈、底栏收起与桌面判定 | 未包含 | 16 | 0/0/0 |
| `2fd4b9f` | fix(network): 备用 DNS 全部查询失败时在报错中保留失败原因（#351） | 未包含 | 2 | 0/0/0 |
| `da987c0` | fix(ui): 修复封面加载与骨架屏切换时的闪烁问题 | 未包含 | 4 | 0/0/0 |
| `5beea2e` | fix(cover): 补上 AES-128-ECB 海报解密，修复黄豆系站源封面空白 | 未包含 | 2 | 0/0/0 |
| `bec3088` | fix(webdav): 支持下载跨主机 302 重定向并避免代理透传 gzip（#338） | 未包含 | 3 | 0/0/0 |
| `317e697` | fix(follow): 修复新一季更新提醒漏报并新增追剧页手动刷新与下拉刷新（#333） | 未包含 | 14 | 0/0/0 |
| `80303fb` | fix(player): 将弹幕设置入口限定为 Android 手机 | 未包含 | 5 | 0/0/0 |
| `261c817` | fix(source): 红果剧集下架时提示已下架或不存在 | 未包含 | 8 | 0/0/0 |
| `b3216f3` | fix(player): 隐藏 Windows 端无效的后台播放开关 | 未包含 | 5 | 0/0/0 |
| `40d1b89` | fix(network): 完善 DoH 兜底触发条件与 IP 备选端点，修复 Windows DNS 返回 NODATA 时设备注册失败（#331） | 未包含 | 4 | 0/0/0 |
| `a64d2d3` | fix(player,network): 修复 Windows 切集卡帧闪退、移动端网络卡死转圈及 iOS 画中画误弹（#336） | 未包含 | 25 | 0/0/0 |

### perf（0 已一致 / 0 需核对 / 5 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `139c057` | perf(cover): 优化 AES-128-ECB 封面解密为预初始化密钥与 256B 探针并整合单测（#342） | 未包含 | 3 | 0/0/0 |
| `09683df` | perf(ui): 优化窗口缩放与拖动性能，消除逐像素重建、布局抖动与模糊重算 | 未包含 | 24 | 0/0/0 |
| `528ae30` | perf: 进一步优化全链路性能并修复并发落盘、缓存与播控状态问题 | 未包含 | 62 | 0/0/0 |
| `c682369` | perf: 全面优化启动、浏览、弹幕与播放全链路性能 | 未包含 | 58 | 0/0/0 |
| `853e67c` | perf(player): 优化移动端播放与待机功耗，启用 Android 原生 SurfaceView 直通输出（#328） | 未包含 | 31 | 0/0/0 |

### refactor（0 已一致 / 0 需核对 / 3 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `3408488` | refactor(cover): 将 coverDecrypt 改为 api 2 模块能力并移除核心硬编码密钥（#348） | 未包含 | 7 | 0/0/0 |
| `e8c6928` | refactor(settings): 精简重组设置页分组与文案，并生效自动连播/预加载偏好及修正存储统计 | 未包含 | 19 | 0/0/0 |
| `8012236` | refactor(player): 调整弹幕设置入口位置并覆盖横屏、桌面与平板（#338） | 未包含 | 6 | 0/0/0 |

### docs（0 已一致 / 0 需核对 / 2 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `e6fecb5` | docs: 同步 coverDecrypt 说明与更新日志 | 未包含 | 2 | 0/0/0 |
| `692288c` | docs(changelog): 红果剧集下架提示已通过实机验证 | 未包含 | 1 | 0/0/0 |

### ci（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `00a8667` | ci(release): 合并发布工作流至 main，定时自动构建 pre-release 且手动可选发布类型 | 未包含 | 4 | 0/0/0 |

### test（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `5a81f7b` | test(ui): cover navigation motion, scroll tracking and typography | 未包含 | 5 | 0/0/0 |

### other（0 已一致 / 0 需核对 / 2 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `0ff7b14` | Enable V1 signing for Android app | 未包含 | 1 | 0/0/0 |
| `6a56e0e` | build(linux): 默认下载校验 mpv 0.42.0 预编译依赖包并精简工作流依赖 | 未包含 | 3 | 0/0/0 |
