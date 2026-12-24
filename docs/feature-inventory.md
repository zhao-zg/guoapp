# 自有功能清单

合入上游 `Xanerix/guoapp` 时，下面这些能力与入口必须保留。上游改动自动进来，
撞到这些文件就停下人工处理；**同名文件逐个三方核对，不整文件覆盖**。

差异文件全量见 `docs/upstream-status.md` 的「自有差异」段（用
`python scripts/upstream_status.py` 生成）。

## 搜索与换源

- 聚合搜索：搜索页默认搜全部站源，按源筛选，结果卡片可点来源行直接选源。
- 联想词：本机聚合各站源联想词，轮流取以免单个源占满。
- 换源：详情页「换源」按钮 + 播放失败面板，列出每个站源的全部匹配条目；
  查找跳过已检测为不可用的站源，单源超时 5 秒，先返回的站源候选立即展示，
  已知不可用的站源在选择列表里标出「不可用」。
- 文件：`lib/features/sources/search_aggregate.dart`、`lib/features/sources/search_local.dart`、`lib/features/sources/source_switch.dart`、
  `lib/ui/search/search_page.dart`、`lib/ui/widgets/source_picker.dart`、
  `lib/ui/player/source_switch_sheet.dart`、`lib/ui/detail/detail_page.dart`、
  `lib/ui/detail/television_detail.dart`
- 测试：`test/search_aggregate_test.dart`、`test/search_local_test.dart`、
  `test/source_switch_test.dart`、`test/drama_merge_test.dart`

## 电视端原生播放页与输出策略

- 原生播放页、直通隧道、输出格式与 HDR/杜比视界判定、软解选择器、SurfaceView 宿主。
- 文件：`android/.../NativePlaybackActivity.kt`、`NativePlaybackCache.kt`、
  `player/ExoPlayerHost.kt`、`player/ExoPlayerHostTracks.kt`、`player/ExoPlayerHostGeometry.kt`、`player/ExoPlayerHostState.kt`、`player/DeviceOutputCapabilities.kt`、`player/OutputFormats.kt`、
  `player/PlaybackOutputProfile.kt`、`player/PlayerConstants.kt`、`player/render/*.kt`、
  `player/surface/VideoSurfaceHost.kt`、`lib/features/player/native_playback.dart`、
  `lib/ui/player/television_player_page.dart`、`lib/features/player/playback_handle.dart`
- 说明文档：`doc/playback-output-architecture.md`
- 画质：`lib/features/catalog/drama_quality.dart`、`test/drama_quality_test.dart`

## 弹幕覆盖层

- SurfaceView 路径用原生 PlatformView 覆盖层渲染弹幕；Texture 路径走 Flutter 渲染。
- 文件：`android/.../DanmakuOverlayView.kt`、`DanmakuPlatformViewFactory.kt`、
  `lib/ui/player/danmaku_overlay.dart`、`lib/features/player/danmaku_controller.dart`

## 应用内更新直装

- 检查更新优先通过 gh-proxy 等镜像并发查询 releases.atom 与 GitHub API，镜像不可用时回退网页端点与 releases.atom（不吃 API 配额）；应用内下载并直接安装，下载失败时不再自动打开浏览器。
- Android 下载 APK 后拉起系统安装器；Windows / macOS / Linux 由原生核心下载安装包到本地并打开安装程序或镜像，桌面端不再依赖浏览器下载。
- 电视端更新弹窗只保留应用内下载安装，不显示「打开发布页」；已支持应用内更新的平台缺少安装包地址时只提示失败，不跳转浏览器。
- 文件：`lib/features/update/app_update_install.dart`、`lib/features/update/desktop_update_install.dart`、
  `lib/features/update/app_update_download.dart`、`lib/ui/update_prompt.dart`、
  `android/.../ApkInstaller.kt`、`android/.../res/xml/file_paths.xml`、
  `native/core/app_update.go`、`native/core/app_update_query.go`、`native/core/app_update_download.go`、
  `native/core/app_update_test.go`、`native/core/app_update_download_test.go`

## 首启装源与模块索引

- 首次启动选装站源弹窗（含电视端焦点与尺寸适配）、模块安装流程、模块在线更新提醒。
- 站源整包导入：本地 .zip、下载地址与局域网传输支持包含多个站源的安装包，读包后列出清单，
  确认后逐个安装并启用，无法识别的条目跳过；单站源安装包仍走原来的更新确认。
- 文件：`lib/ui/modules/first_run_modules.dart`、`lib/ui/modules/module_install.dart`、
  `lib/features/sources/source_modules.dart`、`lib/features/sources/module_probe.dart`、
  `lib/features/sources/module_health_runner.dart`、`lib/ui/modules/module_health_views.dart`、
  `native/core/module_index.go`、`native/core/module_probe.go`、`native/core/module_install.go`、
  `native/core/module_cloud_update_test.go`、`test/first_run_modules_test.dart`、`test/module_probe_test.dart`
- 站源可用性：在线仓库与首次启动列表按索引条目的 `requirements` 标注「需登录」「需配置」；
  已安装模块在后台并发探测（默认 8 个并发），完成一个立即补下一个，
  不可达的站源会很快返回失败而不是等到超时；结果每 300ms 合并写盘并缓存状态与时间；
  首页为空即记为未返回内容；检测为不可用的模块在选择列表与卡片标题旁标出「不可用」，失败只提示不阻断启用。
- 站源切换面板（标题栏地球按钮）：按分类列出可切换站源，检测为不可用的模块在名称下标出「不可用」并排到分类末尾；
  打开面板时会后台补测缺失或过期的健康记录，测到结果即时刷新标记（不依赖先打开模块页）。

## 直播

- 独立直播页（手机 / 平板 / 桌面网格，电视三栏）、分区与频道、节目单、收藏与最近观看、
  播放页换台与节目单、api 3 的 `live` 能力。
- 电视直播站源（zhibo）随安装包内置：构建时从 `zhao-zg/zhibo` 取 `manifest.json` 与
  `main.js` 打进包内，首次启动即出现在站源列表，无需去模块商店安装；
  以后仍可由模块商店 / 云更新覆盖为新版本。
- 入口：一级页面顶栏「电视直播」小按钮（手机 / 平板 / 桌面）与电视头部按钮；
  只推入直播页、不改当前站源，返回回到原页面与原站源。
- 文件：`lib/ui/live/live_catalog.dart`、`lib/ui/live/live_page.dart`、
  `lib/ui/live/television_live_page.dart`、`lib/ui/live/live_channel_tile.dart`、
  `lib/ui/live/live_playback.dart`、`lib/ui/player/live_guide.dart`、
  `lib/ui/player/live_channel_panel.dart`、`lib/ui/player/live_switch.dart`、
  `lib/ui/widgets/television_panel.dart`、`lib/ui/widgets/television_style.dart`、
  `native/core/app_live.go`、`native/core/provider_live.go`
- 说明文档：`doc/live-epg-design.md`、`doc/tv-live-redesign.md`
- 测试：`test/live_catalog_test.dart`、`test/live_switch_test.dart`、
  `test/live_models_test.dart`、`test/live_sync_test.dart`、
  `test/live_chapter_smoke_test.dart`、`native/core/app_live_test.go`

## 站源与发现页

- 发现页站源胶囊、分类签名、封面加载与网格/卡片。
- 文件：`lib/ui/explore/explore_page.dart`、`lib/ui/explore/source_actions.dart`、
  `lib/ui/widgets/source_bar.dart`、`lib/ui/widgets/drama_grid.dart`、
  `lib/ui/widgets/cover_image.dart`、`lib/ui/widgets/drama_tile.dart`、
  `lib/ui/shell/app_shell.dart`

## 本机存储、模型与桥

- `lib/features/bridge/core_bridge.dart`、`lib/core/bridge/*`、`lib/features/bridge/*`、`lib/core/contracts/*`、`lib/features/storage/local_store.dart`、`lib/core/models.dart`、
  `native/core/app_runtime.go`、`native/core/action_registry.go`、`native/core/action_authorization.go`、`native/core/native_requests.go`、
  `native/core/models.go`、`native/core/app_catalog_cache.go`、`native/core/app_cover_decode.go`、`native/core/app_cover_memory.go`、`native/core/app_playback_perf.go`、`test/fixtures/bridge/actions.json`、
  `lib/features/player/playback_preferences.dart`、`lib/features/player/playback_preloader.dart`、`lib/features/player/playback_session.dart`、
  `lib/features/player/playback_session_controls.dart`、`lib/features/player/playback_session_health.dart`、`lib/features/player/playback_session_playback.dart`、
  `lib/features/player/playback_session_skip.dart`、`lib/features/player/playback_session_sync.dart`、`lib/features/player/playback_timeline.dart`、
  `lib/features/player/playback_trace.dart`、`lib/storage/local_files.dart`、`lib/features/storage/local_store_bootstrap.dart`、
  `lib/features/storage/local_store_persistence.dart`、`lib/features/storage/local_store_settings.dart`、`lib/features/storage/local_store_library.dart`、
  `lib/features/storage/local_store_sync.dart`、`lib/features/storage/local_store_profiles.dart`、
  `lib/features/player/android_exo_player.dart`、`lib/core/app_language_en.dart`

## 目录收敛

- 已将原根目录源码迁移到 `lib/core/`、`lib/features/` 与 `lib/storage/`，根目录仅保留 `lib/main.dart`。
- 播放大文件继续拆分：播放会话、详情页、模块页、应用壳层仅保留对外入口，具体界面与逻辑位于同目录子文件；Android 播放宿主拆分轨道、画面尺寸与状态扩展。
- 文件：`lib/features/catalog/catalog_sort.dart`、`lib/features/follow/follow_state.dart`、`lib/features/follow/follow_list.dart`、`lib/features/player/drama_skip_range.dart`、`lib/core/reading_models.dart`、`lib/features/reader/reader_progress.dart`、`lib/storage/download_preferences.dart`、`lib/storage/local_profiles.dart`、`lib/storage/local_snapshot.dart`、`lib/storage/local_files.dart`
- 播放器选集与分季弹层独立为 `lib/ui/player/episode_sheets.dart`，播放偏好保存失败提示与变更包装统一到 `lib/ui/player/player_feedback.dart`。
- 本地存储按设置、历史/收藏关注、档案备份与同步元数据拆分为 part 文件；观看进度等非关键写按文件合并并跳过相同快照，生命周期暂停/分离/退出前等待 flush。

## 播放性能观测

- 播放会话在暂停、切集、完成与销毁时输出脱敏性能汇总，原生解析、预加载、模块调用和流代理输出阶段耗时。
- 文件：`lib/features/player/playback_trace.dart`、`lib/core/diary_service.dart`、`native/core/app_playback_perf.go`、
  `scripts/playback_report.py`、`docs/playback-performance.md`
- 说明：日志页的 `[Video] perf` 与 `[Perf]` 行可直接用统计脚本计算 P50/P90；无痕模式不写入。

## 构建与发布

- `.github/workflows/build.yml`、`.github/workflows/checks.yml`、`.github/workflows/sync-upstream.yml`、
  `.github/ISSUE_TEMPLATE/feature.yml`、`scripts/*.py`、`android/app/build.gradle.kts`、
  `android/gradle.properties`、`pubspec.yaml`、`worker/src/index.js`、
  `native/darwin_mpv/build.py`、`native/linux_mpv/build.py`、`native/module_example/*`

## 合并验收

1. `cd native && go build ./core/ && go vet ./core/` 通过。
2. `flutter analyze` 无 error。
3. `flutter test` 全绿（UI 类问题按仓库约定直接开界面看）。
4. `python scripts/upstream_status.py` 重新生成后，本清单每一条的功能入口都还在。
5. `pubspec.yaml` 版本号与 `CHANGELOG.md` 按仓库规则更新；未实机验证的改动标开发快照。

> AI生成
