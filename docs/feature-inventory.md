# 自有功能清单

合入上游 `Xanerix/guoapp` 时，下面这些能力与入口必须保留。上游改动自动进来，
撞到这些文件就停下人工处理；**同名文件逐个三方核对，不整文件覆盖**。

差异文件全量见 `docs/upstream-status.md` 的「自有差异」段（用
`python scripts/upstream_status.py` 生成）。

## 搜索与换源

- 聚合搜索：搜索页默认搜全部站源，按源筛选，结果卡片可点来源行直接选源。
- 联想词：本机聚合各站源联想词，轮流取以免单个源占满。
- 换源：详情页「换源」按钮 + 播放失败面板，列出每个站源的全部匹配条目。
- 文件：`lib/search_aggregate.dart`、`lib/search_local.dart`、`lib/source_switch.dart`、
  `lib/ui/search/search_page.dart`、`lib/ui/widgets/source_picker.dart`、
  `lib/ui/player/source_switch_sheet.dart`、`lib/ui/detail/detail_page.dart`、
  `lib/ui/detail/television_detail.dart`
- 测试：`test/search_aggregate_test.dart`、`test/search_local_test.dart`、
  `test/source_switch_test.dart`、`test/drama_merge_test.dart`

## 电视端原生播放页与输出策略

- 原生播放页、直通隧道、输出格式与 HDR/杜比视界判定、软解选择器、SurfaceView 宿主。
- 文件：`android/.../NativePlaybackActivity.kt`、`NativePlaybackCache.kt`、
  `player/ExoPlayerHost.kt`、`player/DeviceOutputCapabilities.kt`、`player/OutputFormats.kt`、
  `player/PlaybackOutputProfile.kt`、`player/PlayerConstants.kt`、`player/render/*.kt`、
  `player/surface/VideoSurfaceHost.kt`、`lib/native_playback.dart`、
  `lib/ui/player/television_player_page.dart`、`lib/ui/player/playback_handle.dart`
- 说明文档：`doc/playback-output-architecture.md`
- 画质：`lib/drama_quality.dart`、`test/drama_quality_test.dart`

## 弹幕覆盖层

- SurfaceView 路径用原生 PlatformView 覆盖层渲染弹幕；Texture 路径走 Flutter 渲染。
- 文件：`android/.../DanmakuOverlayView.kt`、`DanmakuPlatformViewFactory.kt`、
  `lib/ui/player/danmaku_overlay.dart`、`lib/danmaku_controller.dart`

## 应用内更新直装

- 检查更新走网页端点与 releases.atom（不吃 API 配额），应用内下载并直接安装。
- 文件：`lib/app_update_install.dart`、`lib/ui/update_prompt.dart`、
  `android/.../ApkInstaller.kt`、`android/.../res/xml/file_paths.xml`、
  `native/core/app_update.go`、`native/core/app_update_test.go`

## 首启装源与模块索引

- 首次启动选装站源弹窗（含电视端焦点与尺寸适配）、模块安装流程、模块在线更新提醒。
- 站源整包导入：本地 .zip、下载地址与局域网传输支持包含多个站源的安装包，读包后列出清单，
  确认后逐个安装并启用，无法识别的条目跳过；单站源安装包仍走原来的更新确认。
- 文件：`lib/ui/modules/first_run_modules.dart`、`lib/ui/modules/module_install.dart`、
  `lib/source_modules.dart`、`native/core/module_index.go`、`native/core/module_install.go`、
  `native/core/module_cloud_update_test.go`、`test/first_run_modules_test.dart`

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

- `lib/core_bridge.dart`、`lib/local_store.dart`、`lib/models.dart`、
  `native/core/app_runtime.go`、`native/core/models.go`、`native/core/app_catalog_cache.go`、
  `lib/playback_preferences.dart`、`lib/playback_preloader.dart`、`lib/playback_session.dart`、
  `lib/android_exo_player.dart`、`lib/app_language_en.dart`

## 构建与发布

- `.github/workflows/build.yml`、`.github/workflows/sync-upstream.yml`、
  `.github/ISSUE_TEMPLATE/feature.yml`、`scripts/*.py`、`android/app/build.gradle.kts`、
  `android/gradle.properties`、`pubspec.yaml`、`worker/src/index.js`、
  `native/darwin_mpv/build.py`、`native/linux_mpv/build.py`、`native/module_example/*`

## 合并验收

1. `cd native && go build ./core/ && go vet ./core/` 通过。
2. `flutter analyze` 无 error。
3. `flutter test` 全绿（UI 类问题按仓库约定直接开界面看）。
4. `python scripts/upstream_status.py` 重新生成后，本清单每一条的功能入口都还在。
5. `pubspec.yaml` 版本号与 `CHANGELOG.md` 按仓库规则更新；未实机验证的改动标开发快照。
