# 播放输出架构重构：杜比视界与音频直通

面向 Android（ExoPlayer/media3 1.11.1）与 mpv 双引擎的“输出策略”重构。目标是把杜比视界（Dolby Vision）、音频直通（audio passthrough）、隧道直通（tunneling）从“写死的参数 + 单文件大杂烩”变成一等公民：**能力探测 → 用户策略 → 构建期应用 → 运行期回报 → 失败自愈**。

## 0. 决策摘要

| 议题 | 结论 |
| --- | --- |
| 是否 fork media3 | **不 fork**。杜比视界用 `MediaCodecVideoRenderer` 子类 + 自定义 `RenderersFactory` 实现；只在确有必要时维护 patch 集 |
| 杜比视界 | 1.11.1 可实现，改动集中在两个 gating（约 40 行）；策略变更走“重建会话 + 续播”，不做热切换 |
| 音频直通 | 1.11.1 **没有**可输出编码样本的音频渲染器（`FfmpegAudioRenderer` 固定出 PCM，`MediaCodecAudioRenderer` 无直通路径），`AudioCapabilities` 只决定“能不能”，不提供“谁来喂”。先走 **mpv 路由**，自定义 passthrough renderer 作为后续可选项 |
| 播放器 API | Dart 侧继续只用 media_kit `Player`（`PlatformPlayer` 插槽），界面零改动 |
| 生效时机 | 统一“下次打开视频时生效”+ 播放中切换时重建并 seek 回原位；native 回传 `requiresRestart` |
| 回滚 | 每个阶段一个提交 + `## 开发快照` 条目；native 忽略 `outputProfile` 即回到现状 |

## 1. 现状体检

事实清单（均已核对代码）：

1. **参数是死的**：[`ExoPlayerBridge.kt`](../android/app/src/main/kotlin/com/buliao/ExoPlayerBridge.kt#L88-L108) 把 `dolbyVisionPolicy = 0`、`audioPassthrough = true` 写死再传进 `ExoPlayerInstance`，但下游只用了 `tunnel`/`software`/`surfaceView` 等。
2. **Dart 侧已经铺好**：`PlaybackPreferences` 已有 `DolbyVisionPolicy` 三态与 `audioPassthrough`（[`playback_preferences.dart`](../lib/playback_preferences.dart#L24)、[`:124`](../lib/playback_preferences.dart#L124-L125)），持久化与默认值已处理；构造与透传在 [`playback_handle.dart`](../lib/ui/player/playback_handle.dart#L104-L115) 和 [`android_exo_player.dart`](../lib/android_exo_player.dart#L121-L132) 完成。
3. **三套渲染管线**：Flutter 纹理/SurfaceView 走 `ExoPlayerBridge`；原生电视页 [`NativePlaybackActivity.kt`](../android/app/src/main/kotlin/com/buliao/NativePlaybackActivity.kt#L209-L215) 自己再建一个 `DefaultRenderersFactory`；两者策略无法统一。
4. **1314 行单体**：通道路由、实例生命周期、渲染器工厂、Surface 宿主、轨道投影、进度上报、诊断全在一个文件里，任何输出改动都要同时改 5 个地方。
5. **没有能力上报**：`Auto` 到底选了 DV 还是 HDR10、直通是否真的生效，Dart 与用户都看不到；[`diagnostics`](../android/app/src/main/kotlin/com/buliao/ExoPlayerBridge.kt#L610-L630) 只有 `dolbyVisionType` 常量。
6. **media3 依赖面收窄**：只引了 exoplayer/database/hls/dash/rtsp/smoothstreaming（[`build.gradle.kts`](../android/app/build.gradle.kts#L87-L97)），`EXTENSION_RENDERER_MODE_ON` 当前没有实际的视频扩展渲染器可加。

现状最大风险不是缺功能，而是**改动无处安放**：新增一个输出能力要横跨 Kotlin 单体、通道协议、Dart 偏好、设置页四处，且无法判断是否真的生效。

## 2. 能力边界（反编译核对 media3 1.11.1）

### 2.1 杜比视界：可在应用层覆盖

`MediaCodecVideoRenderer` 内的两处硬编码：

```java
// supportsFormatInternal(...)
if (SDK_INT >= 26 && VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
        && !Api26.doesDisplaySupportDolbyVision(context)) {
    decoderSupport = DECODER_SUPPORT_FALLBACK_MIMETYPE;   // 256，退回 HEVC 基础层
}

// getDecoderInfos(...)
if (SDK_INT >= 26 && VIDEO_DOLBY_VISION.equals(format.sampleMimeType)
        && !Api26.doesDisplaySupportDolbyVision(context)) {
    List<MediaCodecInfo> alternatives = MediaCodecUtil.getAlternativeDecoderInfos(...);
    if (!alternatives.isEmpty()) return alternatives;
}
```

`doesDisplaySupportDolbyVision` 只读主屏 `getHdrCapabilities().getSupportedHdrTypes()` 是否含 `HDR_TYPE_DOLBY_VISION`。而**实例入口** `supportsFormat(MediaCodecSelector, Format)` 与 `getDecoderInfos(MediaCodecSelector, Format, boolean)` 都是 `protected`，`MediaCodecVideoRenderer.Builder` 与 `protected MediaCodecVideoRenderer(Builder)` 都是公开/可继承的。因此不需要改 media3。

### 2.2 音频直通：1.11.1 只做了一半

- `AudioCapabilities.isPassthroughPlaybackSupported(format)` → `AudioTrackAudioOutputProvider` 用 `getEncodingAndChannelConfigForPassthrough` 以 AC3/EAC3/AC4/DTS 建立 `AudioTrack`。**“能不能播”已经有了。**
- 但没有任何渲染器输出“编码样本”：`FfmpegAudioRenderer.supportsFormatInternal/getOutputFormat` 固定 `AUDIO_RAW` + PCM（已核对 1.11.1 源码）；`MediaCodecAudioRenderer` 字节码里没有 passthrough 分支，只设 `pcmEncoding`。**“谁来喂”没有。**

结论：`AudioCapabilities` 注入只能决定“sink 允许直通”，没有渲染器就等于无声。必须二选一：

- **A（推荐，1~2 天）**：直通请求路由到 mpv 引擎（libmpv `audio-spdif`），Exo 保持 PCM；
- **B（1~2 周）**：自建 `PassthroughAudioRenderer`（`BaseRenderer` 子类，不解码，直接把 `DecoderInputBuffer` 交给 sink），全引擎统一但风险高。

## 3. 目标架构

### 3.1 分层

```
Dart：PlaybackPreferences.output ──► PlaybackOutputController ──► 设置页/诊断页
                                          │  (profile + capabilities)
                                          ▼
Channel "duanju/exoplayer"  create / updateOutput / outputDiagnostics / event{outputState}
                                          ▼
Native：
  player/PlaybackOutputProfile.kt      不可变配置 + revision
  player/DeviceOutputCapabilities.kt   探测与缓存（HDR、DV 解码器、HDMI 编码、tunneling）
  player/OutputPolicy.kt               三态枚举 + resolve()
  player/engine/ExoEngineFactory.kt    ExoPlayer/LoadControl/TrackSelector 组装
  player/render/ExoRenderersFactory.kt buildVideoRenderers/buildAudioRenderers 钩子
  player/render/DolbyVisionRenderer.kt gating 覆盖
  player/render/PassthroughAudioRenderer.kt（可选，阶段 P4）
  player/surface/VideoSurfaceHost.kt   Producer/ImageReader 两种宿主
  player/event/TrackProjector.kt       轨道投影与选择
  player/event/ProgressEmitter.kt      进度/首帧看门狗
  player/ExoPlayerHost.kt              原 ExoPlayerInstance
  ExoPlayerBridge.kt                   只做通道路由 + 实例表
```

拆分依据：**输出策略只允许出现在 `render/` 与 `engine/`，UI 数值只允许出现在 `event/`**；`ExoPlayerBridge` 保留不到 200 行。

### 3.2 通道契约 v2

| 方法 | 入参 | 返回 | 说明 |
| --- | --- | --- | --- |
| `create` | `outputProfile`、`software`、`lowMemory`、`bufferLevel`、`surfaceView`、`maxTextureHeight` | `{id, textureId, useSurfaceView, capabilities}` | `capabilities` 供 Dart 决定设置项可见性 |
| `updateOutput` | `id`、`outputProfile` | `{requiresRestart}` | 已应用返回 false；需要重建返回 true |
| `outputDiagnostics` | `id` | `{dolbyVision, audio, route, hdrTypes, …}` | 用户可读 + 反馈附件 |
| 事件 `outputState` | — | `{dolbyVisionApplied, dolbyVisionReason, audioMode, audioReason}` | 每次起播、切轨、降级后推送 |
| 其余 | — | — | `open/play/seek/tracks/diagnostics` 保持兼容 |

`outputProfile` 结构：

```kotlin
data class PlaybackOutputProfile(
    val dolbyVision: OutputPolicy,      // AUTO / FORCE_ON / FORCE_OFF
    val audioPassthrough: OutputPolicy, // AUTO / FORCE_ON / FORCE_OFF
    val tunnel: Boolean,
    val surfaceView: Boolean,
    val maxTextureHeight: Int,
)
```

Dart 侧 `PlaybackPreferences` 只需把 `audioPassthrough: bool` 升级为三态（`dolbyVisionPolicy` 已是三态），旧快照缺键回落 `auto`，`fromJson` 对未知键不敏感，可直接加字段。

### 3.3 重启语义（唯一允许的切换方式）

- 每次 `create/open` 记录 `profileRevision`；`outputState` 事件带上实际生效值。
- 播放中改策略：Dart 调 `updateOutput` → 需要重建 → 记住 `position`/`rate`/音轨选择 → `dispose` 旧实例 → 用新 profile `create` → `open(同 URL, startMs=position)` → 播放。
- 单集内不重启的唯一例外：`FORCE_OFF` 时立即清空 `Format.colorInfo` 之外没有安全做法，所以不设例外。

## 4. 关键实现

### 4.1 杜比视界渲染器

```kotlin
internal class DolbyVisionRenderer(
    builder: MediaCodecVideoRenderer.Builder,
    private val policy: OutputPolicy,
) : MediaCodecVideoRenderer(builder) {

    private var tunneling = false

    override fun onEnabled(enabled: Boolean, mayRenderStartOfStream: Boolean) {
        super.onEnabled(enabled, mayRenderStartOfStream)
        tunneling = runCatching { configuration.tunneling }.getOrDefault(false)
    }

    override fun supportsFormat(selector: MediaCodecSelector, format: Format): Int {
        val caps = super.supportsFormat(selector, format)
        if (!format.isDolbyVision() || policy == OutputPolicy.AUTO) return caps
        val decoder = if (policy == OutputPolicy.FORCE_ON) {
            RendererCapabilities.DECODER_SUPPORT_PRIMARY
        } else {
            RendererCapabilities.DECODER_SUPPORT_FALLBACK_MIMETYPE
        }
        return RendererCapabilities.create(
            RendererCapabilities.getFormatSupport(caps),
            RendererCapabilities.getAdaptiveSupport(caps),
            RendererCapabilities.getTunnelingSupport(caps),
            RendererCapabilities.getHardwareAccelerationSupport(caps),
            decoder,
        )
    }

    override fun getDecoderInfos(
        selector: MediaCodecSelector,
        format: Format,
        needsDecodingResources: Boolean,
    ): List<MediaCodecInfo> {
        if (!format.isDolbyVision() || policy == OutputPolicy.AUTO) {
            return super.getDecoderInfos(selector, format, needsDecodingResources)
        }
        val target = if (policy == OutputPolicy.FORCE_ON) {
            format
        } else {
            format.buildUpon().setSampleMimeType(MimeTypes.VIDEO_H265).build()
        }
        val infos = MediaCodecUtil.getDecoderInfosSoftMatch(
            selector, target, needsDecodingResources, tunneling,
        )
        return MediaCodecUtil.getDecoderInfosSortedByFormatSupport(context, infos, target)
    }
}
```

要点：

- 只覆盖“是否为 DV 能力”的判断，`getMediaFormat` 里 DV→`video/hevc`+`profile` 的映射是通用的，无需改。
- `FORCE_ON` 且面板不支持 DV 时输出会异常（绿/紫/黑），必须配 `4.3` 的看门狗与自动降级。
- 渲染器工厂必须**自行构建**（继承 `DefaultRenderersFactory`，`buildVideoRenderers` 内 new 子类，不调 `super`），否则会多出一个默认渲染器。

### 4.2 音频直通：先路由，后渲染器

**A 方案（推荐首发）**：`PlaybackHandle` 里按策略选引擎：

```dart
final passthrough = preferences.audioPassthrough == OutputPolicy.forceOn;
final useMpv = !useExoPlayer || passthrough;   // 直通请求走 mpv
```

mpv 侧设置（`media_kit` 透传属性）：

```
audio-spdif=ac3,eac3,dts,dts-hd,truehd
audio-channels=auto-safe
ao=audiotrack
```

要求：`AUTO` 时绝不改变现状（Exo 为主引擎）；`FORCE_ON` 时明确提示“该模式使用 mpv 内核，不支持无感连播”。

**B 方案（阶段 P4，需先过 spike）**：`PassthroughAudioRenderer : BaseRenderer`，`supportsFormatInternal` 仅在 `sinkSupportsFormat(format)` 且 mime ∈ {AC3, E_AC3, E_AC3_JOC, AC4, DTS, DTS_HD} 时返回 `FORMAT_HANDLED`；`onStreamChanged` 调 `audioSink.configure(format)`；`render` 把 `DecoderInputBuffer` 原始字节写入 `audioSink`，并处理 `DISCONTINUITY`/EOS。实现前必须先验证非 PCM `AudioTrack` 在目标机型（TV/盒子/HDMI 功放）的可用性。

### 4.3 能力探测与失败自愈

```kotlin
object DeviceOutputCapabilities {
    fun probe(context: Context): Snapshot   // 进程内缓存，后台线程
}
```

- `hdrTypes`：`DisplayManager.getDisplay(0).hdrCapabilities.supportedHdrTypes`
- `displayDolbyVision`：上面是否含 `HDR_TYPE_DOLBY_VISION`
- `codecDolbyVision`：`MediaCodecList(REGULAR_CODECS)` 是否存在 `video/dolby-vision` 解码器
- `audioEncodings`：`AudioCapabilities.getCapabilities(context)` 无公开的编码列表读取口，逐个 `supportsEncoding()` 探测候选集 `{PCM_16BIT, AC3, E_AC3, E_AC3_JOC, AC4, DTS, DTS_HD}`
- `tunnelSupported`：`Build.VERSION.SDK_INT >= Q && surfaceView`

自愈规则（native 侧实现，Dart 只收事件）：

| 触发 | 动作 |
| --- | --- |
| `FORCE_ON` DV 起播 5s 无首帧，或 `onVideoInputFormatChanged` 报 DV 配置失败 | 降级 AUTO，重建一次，上报 `outputState{dolbyVisionApplied:false, reason:"fallback"}` |
| `FORCE_ON` 直通起播 8s 音频未初始化（无 `onAudioTrackInitialized`）或 `onAudioSinkError` | 降级 PCM，上报 `audioMode:"pcm", reason:"fallback"` |
| 同一 `host`/设备组合连续 2 次降级 | 记住 24h，`AUTO` 下不再尝试强制模式 |

## 5. 设置与 UX

在播放设置卡片（[`settings_sections.dart`](../lib/ui/settings/settings_sections.dart#L264-L336)）追加“输出”分组：

- 杜比视界：`自动（推荐）/ 开启 / 关闭`，副标题展示探测结果，例如“当前面板：HDR10（不支持杜比视界）”；`codecDolbyVision == false` 时只允许关闭并置灰。
- 音频直通：`自动 / 直通 / 解码为 PCM`；`audioEncodings` 为空时提示“未检测到可直通的音频格式”；选择直通时提示当前实现走 mpv（阶段 P3 前）。
- 诊断入口：输出当前 `dolbyVisionApplied`、`audioMode`、`hdrTypes`、`audioEncodings`、`tunnel` 实际值，可直接复制。

原则：**`Auto` 永远是安全默认**，强制项一律带解释与“下次打开视频时生效”。

## 6. 分阶段实施

| 阶段 | 内容 | 验收 | 风险 |
| --- | --- | --- | --- |
| P0 | 纯重构：拆 `ExoPlayerBridge`、引入 `PlaybackOutputProfile`、`create` 回传 `capabilities`，输出行为不变 | 全部真机回归：纹理/SurfaceView/隧道/软硬解/4K/弹幕；`dart analyze` 通过 | 低 |
| P1 | 设置页“输出”分组 + 能力上报 + 诊断字段；两个策略仅记录、不生效 | `Auto` 下码流行为与 P0 完全一致；开关可见性随设备变化 | 低 |
| P2 | 杜比视界生效：`DolbyVisionRenderer` + 看门狗 + 降级 + `outputState` | 支持 DV 的电视：`FORCE_ON` 出 DV，`FORCE_OFF` 出 HDR10；不支持的面板：`FORCE_ON` 自动降级一次且可恢复 | 中 |
| P3 | 音频直通：mpv 路由 + `requiresRestart` + 降级 | AC3/EAC3 功放出声、电视扬声器 PCM 无声；`AUTO` 无变化 | 中 |
| P4 | 统一三条管线（原生电视页复用同一工厂）；可选 B 方案直通渲染器 | 原生页与 Flutter 页同一策略结果；`PassthroughAudioRenderer` spike 结论落地 | 中高 |

每阶段独立可发：P0–P1 无用户可见变化；P2、P3 在 `## 开发快照` 标“未验证”并请实机验证对应平台，验证通过后移除标记。

## 7. 风险与回滚

- **强制 DV**：面板/HDMI 不兼容会绿紫屏或黑屏。靠 P2 看门狗 + 一级降级 + 设置项默认 `Auto` 兜底；诊断可区分 `displayDolbyVision`/`codecDolbyVision`。
- **直通无声**：`AudioCapabilities` 注入过宽会导致 `AudioTrack` 初始化失败。只在 mpv 路由中启用，Exo 不注入。
- **重启抖动**：切策略会重建会话，必须保留 `position`/`rate`/音轨；`updateOutput` 返回 `requiresRestart=false` 时不得重建。
- **管道分叉**：P0 之后禁止在 `ExoPlayerBridge` 内新增业务逻辑；输出相关一律进 `player/`。
- **回滚**：`PlaybackOutputProfile` 全字段可缺省；native 对缺失键回落旧行为（`dolbyVisionPolicy=0`、`audioPassthrough=true` 但不应用）。

## 8. 与 FongMi TV 的对照

| 维度 | TV 的做法 | 本方案 | 原因 |
| --- | --- | --- | --- |
| 杜比视界 | 自维护 media3 分支，AAR 里加 `DolbyVisionOutputPolicy` 与三处 setter | 应用层子类覆盖两个 gating | TV 的 AAR 还捆了 mpv/libass/ffmpeg，不是 drop-in 依赖；我们不承担 fork 维护成本 |
| 音频直通 | 分支的 `FfmpegMotionRenderersFactory` 内含直通能力 | mpv 路由，必要时自建 renderer | 1.11.1 无直通渲染器，fork 成本远大于收益 |
| 生效时机 | `MpvPlayer.setDolbyVisionOutputPolicy` 返回 `Future<Boolean>` 表示是否重载，`PlayerManager` 清选轨并在 buffering 时延时重试 | `updateOutput` 返回 `requiresRestart`，统一“重建 + 续播” | 语义一致，接口更薄 |
| UI | TV 循环三档、手机单选对话框；直通为布尔 | 三态 + 能力说明 + 诊断页 | 短剧用户以“能不能看”为主，需要解释与自愈 |
| 预加载一致性 | `DefaultPreloadManager` 同步设置 | 暂无预加载管理器；`PlaybackSession` 已有 standby 引擎，切换策略时一并重建 | 结构不同 |

## 9. 待验证清单（spike）

1. **S1**：`DolbyVisionRenderer` 在 1.11.1 上覆盖 `supportsFormat`/`getDecoderInfos` 是否足以让 DV 码流进入 DV 解码器（用 `diagnostics.videoDecoderName` 与 `colorTransfer` 验证）。
2. **S2**：mpv `audio-spdif` 在 Android TV/盒子 + HDMI 功放的真实表现（PCM 回退、音画同步）。
3. **S3**：`AudioCapabilities` 在无 HDMI 连接的电视上报告哪些编码（决定 `AUTO` 是否可靠）。
4. **S4**：`FORCE_ON` DV 失败时的看门狗阈值（5s 是否足够，按 `onVideoInputFormatChanged` 更精确）。

## 10. 实施记录（2.0.7+122）

- 已落地：P0 拆分（`ExoPlayerBridge` / `ExoPlayerHost` / `VideoSurfaceHost` / `SoftwareCodecSelector` / `PlaybackOutputProfile` / `DeviceOutputCapabilities`）、P1 设置与能力上报、P2 杜比视界（含首帧看门狗与自动降级）、P3 直通（mpv 路由）、P4 原生电视页复用同一渲染器工厂。
- 通道：`create` / `updateOutput` / `capabilities` + `outputState`、`outputFallback` 事件。
- 按决策门延后：B 方案 `PassthroughAudioRenderer`，需先完成 S2/S3 实机验证；当前 Exo 路径保持 PCM。
- 待实机验证：非杜比视界面板下强制开启的降级表现、mpv 直通在 HDMI 功放上的输出与音画同步。

## 11. 实施记录（2.0.17+157）

- 播放会话拆分为控制、播放、同步、跳过、健康与门面文件，`PlaybackTimeline` 统一节流进度与状态订阅，Android ExoPlayer 进度消费者保持单实例。
- 新增播放性能观测：Dart 会话汇总与 Go 解析、预加载、模块调用、流代理阶段事件写入诊断日志；统计脚本与字段说明见 `docs/playback-performance.md`。
- 存储写入队列补上生命周期 flush 与写入统计；桥接契约与 Go action 注册表拆分完成。
- 设备验证项 S1–S4 仍未完成，B 方案 `PassthroughAudioRenderer` 继续按决策门延后；本次改动标为开发快照。
