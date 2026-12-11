# 上游同步状态

上游：`upstream/main`（0ff7b14）　本仓库：`8fcb97b`

生成时间：2026-12-11 06:31 UTC

重新生成：`python scripts/upstream_status.py`（需要先 `git fetch upstream`）

## 待合入：0 条

上游没有新提交，本仓库已包含 `upstream/main` 的全部内容。

## 自有差异：88 个文件，+7613 / -1191 行

这些文件相对上游被我们改过，**下一次同步的冲突面就是它们**。

| 文件 | + | − |
| --- | --- | --- |
| `android/app/src/main/kotlin/com/guoapp/ExoPlayerBridge.kt` | 45 | 937 |
| `android/app/src/main/kotlin/com/guoapp/player/ExoPlayerHost.kt` | 932 | 0 |
| `android/app/src/main/kotlin/com/guoapp/NativePlaybackActivity.kt` | 465 | 0 |
| `lib/ui/search/search_page.dart` | 409 | 28 |
| `lib/ui/modules/first_run_modules.dart` | 375 | 0 |
| `android/app/src/main/kotlin/com/guoapp/DanmakuOverlayView.kt` | 340 | 0 |
| `lib/search_aggregate.dart` | 308 | 0 |
| `doc/playback-output-architecture.md` | 275 | 0 |
| `android/app/src/main/kotlin/com/guoapp/MainActivity.kt` | 261 | 0 |
| `lib/ui/widgets/source_picker.dart` | 248 | 0 |
| `native/core/app_update.go` | 199 | 6 |
| `android/app/src/main/kotlin/com/guoapp/player/surface/VideoSurfaceHost.kt` | 194 | 0 |
| `lib/ui/update_prompt.dart` | 177 | 10 |
| `lib/ui/widgets/drama_tile.dart` | 107 | 57 |
| `lib/playback_session.dart` | 138 | 2 |
| `lib/source_switch.dart` | 140 | 0 |
| `lib/ui/settings/settings_sections.dart` | 140 | 0 |
| `.github/workflows/build.yml` | 117 | 21 |
| `lib/android_exo_player.dart` | 135 | 2 |
| `lib/ui/player/television_player_page.dart` | 136 | 1 |
| `lib/ui/player/player_surface.dart` | 132 | 2 |
| `lib/app_update_install.dart` | 127 | 0 |
| `lib/ui/player/danmaku_overlay.dart` | 76 | 51 |
| `android/app/src/main/kotlin/com/guoapp/ApkInstaller.kt` | 118 | 0 |
| `test/search_aggregate_test.dart` | 118 | 0 |
| `lib/danmaku_controller.dart` | 103 | 0 |
| `native/core/app_update_test.go` | 102 | 0 |
| `lib/ui/detail/detail_page.dart` | 98 | 2 |
| `test/source_switch_test.dart` | 96 | 0 |
| `android/app/src/main/kotlin/com/guoapp/player/DeviceOutputCapabilities.kt` | 92 | 0 |
| `lib/search_local.dart` | 89 | 0 |
| `lib/playback_preferences.dart` | 84 | 0 |
| `lib/ui/player/playback_handle.dart` | 69 | 12 |
| `lib/ui/shell/app_shell.dart` | 74 | 5 |
| `lib/app_language_en.dart` | 75 | 2 |
| `CHANGELOG.md` | 72 | 1 |
| `android/app/src/main/kotlin/com/guoapp/player/render/DolbyVisionRenderer.kt` | 69 | 0 |
| `lib/native_playback.dart` | 68 | 0 |
| `lib/drama_quality.dart` | 67 | 0 |
| `android/app/src/main/kotlin/com/guoapp/player/render/ExoRenderersFactory.kt` | 64 | 0 |
| …… 其余 48 个文件省略 | | |

## 上游历史比对

- **已一致**：这条提交改到的文件，本仓库内容与上游改完后完全相同。
- **需核对**：部分文件相同、部分不同，我们改过或只吸收了一部分。
- **未包含**：改到的文件我们全都没有或全都不同，需要逐条看是否值得移植。

> 这是内容比对，不是语义判断。我们的自有提交也会让旧的上游提交显示「需核对」。

### feat（0 已一致 / 0 需核对 / 6 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `7cbad19` | feat(player): 播放控件新增弹幕设置入口（#338） | 未包含 | 8 | 0/0/0 |
| `ed104a3` | feat(module): 新增模块 API v2 双档动态域名与全版本重定向校验 | 未包含 | 22 | 0/0/0 |
| `46d525f` | feat(player): 新增退出播放页后继续播放开关与主界面迷你控制条（#329） | 未包含 | 17 | 0/0/0 |
| `2dec26a` | feat(player): 本地已下载剧集切集复用预加载与无缝续播队列（#323） | 未包含 | 3 | 0/0/0 |
| `6e7ee56` | feat(users): 取消多用户前置管理员密码限制并允许按需设密 | 未包含 | 6 | 0/0/0 |
| `9cde6e2` | feat(privacy): 新增用户级无痕浏览模式并阻止数据与缓存落盘（#311） | 未包含 | 34 | 0/0/0 |

### fix（0 已一致 / 0 需核对 / 15 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `da987c0` | fix(ui): 修复封面加载与骨架屏切换时的闪烁问题 | 未包含 | 4 | 0/0/0 |
| `5beea2e` | fix(cover): 补上 AES-128-ECB 海报解密，修复黄豆系站源封面空白 | 未包含 | 2 | 0/0/0 |
| `bec3088` | fix(webdav): 支持下载跨主机 302 重定向并避免代理透传 gzip（#338） | 未包含 | 3 | 0/0/0 |
| `317e697` | fix(follow): 修复新一季更新提醒漏报并新增追剧页手动刷新与下拉刷新（#333） | 未包含 | 14 | 0/0/0 |
| `80303fb` | fix(player): 将弹幕设置入口限定为 Android 手机 | 未包含 | 5 | 0/0/0 |
| `261c817` | fix(source): 红果剧集下架时提示已下架或不存在 | 未包含 | 8 | 0/0/0 |
| `b3216f3` | fix(player): 隐藏 Windows 端无效的后台播放开关 | 未包含 | 5 | 0/0/0 |
| `40d1b89` | fix(network): 完善 DoH 兜底触发条件与 IP 备选端点，修复 Windows DNS 返回 NODATA 时设备注册失败（#331） | 未包含 | 4 | 0/0/0 |
| `a64d2d3` | fix(player,network): 修复 Windows 切集卡帧闪退、移动端网络卡死转圈及 iOS 画中画误弹（#336） | 未包含 | 25 | 0/0/0 |
| `2149ed3` | fix(linux): 升级自包含 libmpv 0.42.0 并修复 AppImage 依赖冲突、X11 EGL、音频与退出崩溃（#271） | 未包含 | 18 | 0/0/0 |
| `1a8ec66` | fix(release): 增强 iOS 侧载更新源跨工具兼容性并补充 SHA-256 校验（#330） | 未包含 | 2 | 0/0/0 |
| `c74dd9e` | fix(player): 修复 iOS PiP 更新节流、mpv 队列切集竞态、macOS 退出兜底与 Windows 下载父目录校验（#332） | 未包含 | 21 | 0/0/0 |
| `e55ae6e` | fix(covers): 清理夹带工作流、还原版本号并优化单字节 XOR 封面解密（#325） | 未包含 | 5 | 0/0/0 |
| `13df39d` | fix(follow): 修复系列目录基线传播、目录归一化校验与代表季元数据合并优先级（#319） | 未包含 | 8 | 0/0/0 |
| `43a0bb9` | fix(danmaku): 整合本地视频在线弹幕与离线缓存 | 未包含 | 5 | 0/0/0 |

### perf（0 已一致 / 0 需核对 / 5 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `139c057` | perf(cover): 优化 AES-128-ECB 封面解密为预初始化密钥与 256B 探针并整合单测（#342） | 未包含 | 3 | 0/0/0 |
| `09683df` | perf(ui): 优化窗口缩放与拖动性能，消除逐像素重建、布局抖动与模糊重算 | 未包含 | 24 | 0/0/0 |
| `528ae30` | perf: 进一步优化全链路性能并修复并发落盘、缓存与播控状态问题 | 未包含 | 62 | 0/0/0 |
| `c682369` | perf: 全面优化启动、浏览、弹幕与播放全链路性能 | 未包含 | 58 | 0/0/0 |
| `853e67c` | perf(player): 优化移动端播放与待机功耗，启用 Android 原生 SurfaceView 直通输出（#328） | 未包含 | 31 | 0/0/0 |

### refactor（0 已一致 / 0 需核对 / 2 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `e8c6928` | refactor(settings): 精简重组设置页分组与文案，并生效自动连播/预加载偏好及修正存储统计 | 未包含 | 19 | 0/0/0 |
| `8012236` | refactor(player): 调整弹幕设置入口位置并覆盖横屏、桌面与平板（#338） | 未包含 | 6 | 0/0/0 |

### docs（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `692288c` | docs(changelog): 红果剧集下架提示已通过实机验证 | 未包含 | 1 | 0/0/0 |

### ci（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `00a8667` | ci(release): 合并发布工作流至 main，定时自动构建 pre-release 且手动可选发布类型 | 未包含 | 4 | 0/0/0 |

### test（0 已一致 / 0 需核对 / 1 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `5f5e9ec` | test(storage): 验证 WebDAV 快照在存储格式迁移后可恢复 | 未包含 | 3 | 0/0/0 |

### other（0 已一致 / 0 需核对 / 4 未包含）

| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |
| --- | --- | --- | --- | --- |
| `0ff7b14` | Enable V1 signing for Android app | 未包含 | 1 | 0/0/0 |
| `6a56e0e` | build(linux): 默认下载校验 mpv 0.42.0 预编译依赖包并精简工作流依赖 | 未包含 | 3 | 0/0/0 |
| `b83ecd4` | build(apple): 默认下载校验 mpv 0.42.0 三端预编译依赖包 | 未包含 | 6 | 0/0/0 |
| `bf83e63` | build(apple): 升级 mpv 至 0.42.0 并统一原生依赖构建 | 未包含 | 23 | 0/0/0 |
