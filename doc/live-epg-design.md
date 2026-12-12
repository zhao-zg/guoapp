# 直播页 + EPG 实施方案

状态：**已实现**（App `dddd82f` 2.0.7+129 / 模块 `zhibo` 2.0.0 / 索引 `cb86c4e`）。
实现时与本文的差异记在 §13，其余按本文落地。

约束（已定，不再讨论）：

- **不新增导航 tab**。直播是独立页面，从发现页的入口条进。
- **电视直播不做时移**：没有进度条、不能 seek、没有回看；左右键不占用。
- 播放器不新开页面，复用现有 `PlaybackPage` 与 2.0.7+128 的直播语义。

---

## 0. 一页纸

| 问题 | 结论 |
|---|---|
| 入口 | 发现页顶部一条「直播」入口条；电视头部加一个快捷按钮 |
| 数据 | 模块新增能力 `live`（`api: 3`），4 个只读导出：分区 / 频道 / 正在播 / 节目单 |
| 起播 | 合成 `Drama` → `repository.detail()` → 用**返回的** detail 开 `PlaybackHandle` → push `PlaybackPage` |
| 换台 | **左右键**（电视 / 桌面 / 横屏统一），按当前分区列表顺序；同一个 `PlaybackSession` 换 detail 重开 |
| EPG | 模块仓库出 `epg.json`，App 只认 `liveNow` / `livePrograms` 两个出口 |
| 电视原生页 | 直播**不进** `NativePlaybackActivity`（它绕过会话，直播语义全部失效） |
| 兼容 | 无 live 模块 → 没有入口条，现状不变；老 App → 商店看不到 api 3 模块 |

---

## 1. 现状（已核实）

| 项 | 位置 | 现状 |
|---|---|---|
| 模块能力表 | `native/core/module_loader.go:33` | 12 种，无 `live` |
| 模块 API 上限 | `module_loader.go:22` | `moduleAPIVersion = 2` |
| 能力 → Go 接口 | `module_capabilities.go` | 每种能力一个接口，`jsProvider` 用 `p.call(ctx, "导出名", …)` 转调 |
| 站源能力下发 | `app_source_list.go:23` `sourceList()` | 按接口断言序列化，Dart `SourceSite.fromJson`（`models.dart:31`）读取 |
| drama id 格式 | `provider_registry.go:365-381` | `"<source>:<sourceId>"`；`SplitProviderDramaID` 要求冒号前缀是**已注册站源** |
| detail 调用 | `app_runtime.go:745` `nativeDetail` | 先 `SplitProviderDramaID(drama.ID)` 再 `p.Detail(ctx, sourceID)` |
| resolve 调用 | `core_bridge.dart` `'action': 'resolve'` | 传 `drama.toJson()` + `episode.raw`；Go 侧 `provider_media.go:89` 按 **chapter.source** 找 provider，为空才取 drama 前缀 |
| 换线路 | `app_playback_routes.go:269` `nativeNextPlayback` | 用 `engine.playbacks[session]` 里的候选池 `index++`，**不依赖 chapter** |
| 直播语义 | `83a9ee5` | `Episode.live` → 不续播、不记历史、`seekTo/seekBy` 短路、进度条换角标、失败面板「换一条线路」 |
| 电视原生页 | `television_player_page.dart:157-184` | `nativeTelevisionPage` 开启时把 URL 直接交给 Kotlin `NativePlaybackActivity`，**不经 `PlaybackSession`** |
| 电视按键 | `television_player_page.dart:451-523`、`NativePlaybackActivity.kt:379-425` | 左右 = seek（控件隐藏时）/ 行内移动（可见时），上下 = 行间 / 进度条 |
| 桌面按键 | `desktop_player_bindings.dart` | 左右 = 快退/快进，上下 = 音量 |
| 跨 detail 播放 | `playback_session.dart` `_switchSeason` | 已有「`repository.detail()` → 换 `detail` → `play()`」的成熟路径 |
| 模块缓存 | `module_host.go:35-36, 376-419` | `host.cacheGet/cacheSet`，单值 ≤1MB、≤512 项、挂在 `jsProvider` 上（随模块存活） |
| `host.fetch` 限制 | `module_script.go:574` `allowedAddress` | 只放行 manifest `hosts`；响应上限 `ProviderMaxBodyBytes = 20MB` |
| 直播模块 | zhibo 1.1.3 | 886 频道 / 1706 线路；`detail()` 返回单章节 `mediaType: "live"`，id 用 `host.dramaId` / `host.chapterId` |

---

## 2. 目标 / 非目标

**P1–P2 要做到**
- 发现页入口条 → 独立直播页（手机 / 平板 / 桌面 / 电视四套布局）。
- 频道列表显示「正在播 / 接下来」（无 EPG 时只显示台名）。
- 点一下即播，不经详情页；失败不进播放页。
- 电视端：左右键换台、确认 = 起播、菜单 = 节目单、返回 = 回列表。
- 单频道节目单面板（今天 / 明天）。
- 老模块与老用户零回归。

**不做**
- 时移 / 回看 / 录播 / seek（**电视直播明确不需要**）。
- 导航 tab。
- 预约提醒、按节目找频道、用户自贴 m3u（P3 之后或模块侧）。

---

## 3. 模块接口（契约）

### 3.1 能力与版本

```json
{ "api": 3, "capabilities": ["live"] }
```

- `moduleAPIVersion` 2 → 3。`parseModuleIndex` 用 `usable()` 过滤（`module_index.go:90`），
  **老 App 的商店直接看不到 api 3 模块**，不会装坏；手工安装会报「模块接口版本为 3，当前应用支持 1~2」。
- 普通影视模块**不要**升 api 3，保持 1/2。
- 需要同步：`guoapp-modules/.github` 里 `check_module.py` 的 `API_VERSIONS` 改成 `(1, 2, 3)`。
- 升级路径：已装 zhibo 1.1.3 的用户收到 2.0 时是普通模块更新。索引比较走 `prefersIndexEntry`
  （先比 api 再比版本，`module_index.go:69`），云更新走 `newerModuleVersion`（只比版本，
  `module_bundled.go:133`）。两条路都会选到 2.0。
- **发布顺序：先 App 后模块**。并且 zhibo 仓库**必须继续发布 `channels.json`**，
  停在 1.1.3 的老 App 靠它热更线路。

### 3.2 导出（JS）

```js
liveCategories() -> [{ id, name }]                 // 数组顺序 = 展示顺序

liveChannels(category) -> [{                       // category 为空 = 全部；一次返回全量
  id,        // 频道稳定 id（收藏/最近观看用它），跨版本不变
  dramaId,   // 完整 provider drama id = host.dramaId(sourceId)，形如 "zhibo:live_9283474d"
  name, logo, group, number,
  lines,     // 线路条数，仅展示
  epg,       // 是否有节目单；缺省 true
}]

liveNow(ids) -> { "<id>": { now: {start,end,title,description?} | null,
                            next: {start,end,title} | null } }

livePrograms(ids, from, to) -> { "<id>": [{start,end,title,description?}] }   // 毫秒，按 start 升序
```

- `ids` 一批最多 120 个，App 分批。没有 EPG 的频道**不出现在返回的 map 里**（只允许这一种形态，
  不要既缺 key 又给空数组）。
- `liveNow` 每次请求现算 now/next，App 不缓存结果。

### 3.3 三条硬契约

1. **`dramaId` 必须能被本模块的 `detail()` 接受**，并返回**恰好 1 个** `mediaType: "live"` 的章节。
   原因：`nativeDetail` 会 `SplitProviderDramaID`，冒号前缀必须是已注册站源；`DramaDetail.live`
   判首集，混入普通章节会让整页直播化或反过来丢掉直播语义。
2. **章节 `source` 字段 = 模块 id**。`provider_media.go:91` 优先用 `chapter.Source` 找 provider；
   空 `source` 才回退到 drama 前缀。模块现有写法（`source: host.source`）已满足，写进文档防回归。
3. **`id` 跨版本稳定**；下线 = 从 `liveChannels` 移除，App 把收藏灰显。

检查方式：模块仓库加一个自检脚本（跑 `liveChannels` → 抽样 `detail` → 断言 1 章 + `mediaType`），
App 侧运行时断言（起播前检查 `detail.live`，不满足就当普通剧集打开详情页并记日记）。

---

## 4. Go 侧

```go
// provider_registry.go
type LiveCategory struct{ ID, Name string }
type LiveChannel struct {
    ID, DramaID, Name, Logo, Group, Number string
    Lines int
    EPG   *bool
}
type LiveProgram struct{ Start, End int64; Title, Description string }
type LiveWindow  struct{ Now, Next *LiveProgram }

type LiveProvider interface {
    LiveCategories(ctx context.Context) ([]LiveCategory, error)
    LiveChannels(ctx context.Context, category string) ([]LiveChannel, error)
}
type LiveGuide interface {
    LiveNow(ctx context.Context, ids []string) (map[string]LiveWindow, error)
    LivePrograms(ctx context.Context, ids []string, from, to int64) (map[string][]LiveProgram, error)
}
```

| 文件 | 改动 |
|---|---|
| `module_loader.go` | `moduleAPIVersion = 3`；`"live": {LiveProvider, LiveGuide}` |
| `module_capabilities.go` | `jsProvider` 补 4 个方法，`p.call` 到同名导出 |
| `app_source_list.go` | `Live bool` + `providerAs[LiveProvider]` |
| `app_runtime.go` | `nativeInput` 加 `ChannelIDs []string` / `From` / `To`；新增 `case "liveCategories", "liveChannels", "liveNow", "livePrograms"` |
| `app_live.go`（新） | 见下 |

`app_live.go` 职责：

- **分批**：`ids` 按 120 切片，批间并发上限 4（模块实例是串行 goja，并发只省排队不省 CPU）。
- **校验**：`dramaId` 过 `SplitProviderDramaID` 且 `source == 模块 id`，否则整条丢弃并写一条诊断
  （不让坏数据流到播放）。`start < end`、`end > 0`，否则丢弃该节目。
- **去抖**：同一 `(source, category)` 的并发 `liveChannels` 合并成一次模块调用。
- **不做 TTL 缓存**。理由：频道与 EPG 的时效由模块决定（zhibo 进程内缓存 + `host.cacheSet`），
  Go 再叠一层只会让热更延迟生效。模块返回慢是模块的问题，不在 App 层遮掩。
- 单次调用沿用 `moduleCallTimeout = 60s` 上限，但 App 侧请求超时设 **12s**（见 §5），
  首开 EPG 超过 12s 就先展示无 EPG 形态。

---

## 5. Dart 侧

### 5.1 模型与仓储

```dart
// models.dart
class LiveChannel  { id, dramaId, source, name, logo, group, number, lines, epg }   // epg 与 JSON 同名
class LiveProgram   { start, end, title, description;  bool contains(DateTime t) }
class LiveWindow    { now, next }
// SourceSite 增加 live 字段（对齐 nativeSourceInfo）

// core_bridge.dart（AppRepository + NativeRepository）
Future<List<LiveCategory>> liveCategories(String source);
Future<List<LiveChannel>>  liveChannels(String source, {String category = ''});
Future<Map<String, LiveWindow>>      liveNow(String source, List<String> ids);
Future<Map<String, List<LiveProgram>>> livePrograms(String source, List<String> ids,
                                                    {required DateTime from, required DateTime to});
```

- 四个动作加进 `_browseActions`（走 `_authorize(source, browse: true)`）、`_sourceTimeoutActions`、
  `_cancellableReadActions`（现有 `core_bridge.dart:1004-1059`）。
- `_call` 的超时表（`core_bridge.dart:1107-1118`）给这四个动作单独一档 **12 秒**
  （现在是统一 70 秒；首开直播页不能被 EPG 拖住）。
- scope 命名 `liveNow-<source>-<分区>`，切分区时 `cancelRead` 只取消对应的读。
- `SourceSite.values` 只含 `available` 的站源；入口条用
  `SourceSite.values.where((s) => s.live && store.allowsSource(s.id))`。

### 5.2 起播（**核心流程，必须按这个顺序**）

```dart
Future<void> _play(LiveChannel channel) async {
  final drama = Drama(id: channel.dramaId, source: channel.source,
                      title: channel.name, cover: channel.logo);
  final DramaDetail detail;
  try {
    detail = await repository.detail(drama);              // ① 真的调 detail()
  } catch (error) {
    _say(tr('该频道暂时无法播放'));                          // ② 失败留在列表
    return;
  }
  if (!detail.live) { /* 契约被破坏：记日记，按普通剧集走详情页 */ }
  final handle = PlaybackHandle(repository: repository, store: store,
                                 detail: detail,          // ③ 用返回的 detail
                                 index: 0, position: 0, preopen: false);
  handle.session.start(0, position: 0);
  await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(builder: (_) => PlaybackPage(store: store, handle: handle)));
}
```

为什么不能用「合成 detail + 空 `videoUrl`」：
`resolve` 把 **`episode.raw`** 原样交给模块（`core_bridge.dart` `resolve`），章节里的
`videoUrl` / `id` 是模块给的。zhibo 的 `resolveMedia` 恰好会对空 `videoUrl` 回退查表，
所以合成 detail 在它身上**碰巧能播**——换任何别的模块就黑屏。必须走 ①。

为什么 `preopen: false`：直播没有「下一集」可预开，备用播放器白白占一路解码器。
（`PlaybackHandle` 的 `standby` 在 `playback_handle.dart:135` 由 `preopen && preload` 决定。）

`PlaybackPage`（`playback_page.dart`）会按形态自动选 `Portrait / Landscape / Television / Audio` 页，
直播不需要新播放页。`hasNext/hasPrevious` 对单章节为 false，现有「上一集/下一集」按钮自动灰掉。

### 5.3 换台

复用 `_switchSeason` 的模式（`playback_session.dart:943-985`）：**保留会话，换 detail 重开**。新增：

```dart
/// 直播换台：切到 next（已由调用方按 LiveNeighbors 解析好）。失败返回 false，会话停住并提示。
Future<bool> switchLive(Drama next) async { ... }
```

实现要点（照 `_switchSeason` 逐行抄，去掉季 / 续播 / `seasons` 的部分）：
- 重入保护 + `_generation` ticket；先 `_dropStandby()`、`_preloader.clear()`。
- `final detail = await repository.detail(next)`；**成功后**才 `this.detail = detail; _online = false;
  _recovery.reset(); _openedIndex = -1; await play(0)`。返回的 detail 必须 `live`，否则当契约破坏处理。
- **失败时的画面**：`detail` 没换，所以仍是**旧台**；`_switchSeason` 失败调 `_stop()`
  （`playback_session.dart:905-911`，只是暂停 + 记进度，不清 `detail`、不关会话）。
  直播沿用：旧台画面停住、`_playIntent = false`，会话还在，左右键仍可再按。UI 提示「换台失败」。
  不要在失败时把 `detail` 换成新台——那样用户会对着一个播不出来的黑屏。
- 不调 `saveProgress()`（直播不记进度）。
- **防抖 300ms 放在 UI 层**（电视 `_key`、桌面 `invoke` 各一处），会话层只保证最后一次生效。
- 不复用 `switchRoute()`（那是同频道换线路，走 `nativeNextPlayback`）。

换台顺序 = 用户进入播放页时所在的「分区列表」（不是全量 886 个）。直播页在 push 前构造
`LiveNeighbors(order: List<LiveChannel>, indexOf: (LiveChannel) => int)`，挂在
`PlaybackHandle` 上（新字段，默认 `null`），播放页和 `PlayerInputController` 都从 `handle.neighbors` 取。
到头了（第一个 / 最后一个）提示「已经是第一个频道 / 最后一个频道」，不循环。

直播会话**不会被预加载**：`_syncPreload` 在 `!hasNext` 时直接判 ineligible（`playback_session.dart:770-780`），
单章节天然满足，所以换台不会去预取下一个频道的流。

### 5.4 按键

| 端 | 键 | 现状 | 直播时 |
|---|---|---|---|
| 电视 | 左 / 右 | 控件隐藏：seek ±10s（`_step`）；控件可见：行内移动 | **换上一个 / 下一个台**（两种可见性下都换） |
| 电视 | 上 / 下 | 行间移动 / 进度条 | 不变 |
| 电视 | 确认 | 播放 / 暂停 | 不变 |
| 电视 | 返回 | 先收起控件，再退出页面 | 不变（退出即回直播列表） |
| 电视 | 菜单键 / 长按 | — | 节目单对话框 |
| 桌面 / 横屏 | ← / → | 快退 / 快进（`desktop_player_bindings.dart:210-217`） | **换台**（`seekBy` 对直播已返回 `null`，是死键） |
| 桌面 / 横屏 | ↑ / ↓、滚轮 | 音量 | 不变 |
| 桌面 | PageUp / PageDown | 上 / 下一集 | **也换台**（单章节下原本就是「已经是第一集」的提示） |

选左右而不是上下的原因：直播 seek 已被 `seekBy` 短路，左右在直播下是**死键**；
上下是控件行间导航（电视）和音量（桌面），占掉会破坏焦点链或顶掉音量。

实现只有两处，不要在各页各写一套：

1. `player_input.dart` `invoke()`（`:59-97`）—— 桌面、横屏、竖屏都走这里。
   在 `seekForward || seekBackward` 和 `nextEpisode || previousEpisode` 两个分支前加
   `if (playback.live) { onSwitchChannel?.call(±1); return; }`，给 `PlayerInputController`
   加一个可选的 `onSwitchChannel`。直播下 `seekBy` 本来就返回 `null` 且不弹提示，改成换台没有副作用。
2. `television_player_page.dart` `_key()`（`:451`）—— 电视自己的按键处理。
   在 `if (!_visible)` 之前加 `if (_session.live && horizontal != 0) { 换台; return handled; }`，
   控件可见且焦点在行内时同样拦截。`mediaTrackNext/Previous` 已映射到 `_episode(±1)`（`:468-473`），
   直播下 `_episode` 转调换台。

换台目标由 `LiveNeighbors`（§5.3）提供；为 `null`（从详情页或搜索进来的直播）时左右键保持原样。

### 5.5 电视原生页：直播不进

`_launchNativeTelevision()`（`television_player_page.dart:157`）在 `nativeTelevisionPage` 开启时
把播放交给 Kotlin，绕过会话。加一行：

```dart
if (_session.live) return;   // 直播依赖会话的换线 / 换台 / 无进度语义，不进原生页
```

这是一行改动，P1 必做；否则开了「电视端原生播放页」的用户换台、换线全失效。

### 5.6 直播页布局

入口条（发现页 `_grid` 的 `heroSection` 之后、网格之前插一个 `SliverToBoxAdapter`；
电视端同样位置，成为网格前第一个可聚焦项）：

```
┌──────────────────────────────────────────┐
│ ● 直播   886 个台 · 正在播：新闻联播      › │
└──────────────────────────────────────────┘
```

- 左右边距与网格一致（`inset`，`explore_page.dart:209`），不另对齐 `SourceBar`。
- 没有 EPG 时只显示台数；模块没起来（`liveChannels` 失败）时显示「直播 · 点击重试」。
- 不做「可关闭」：关掉后用户找不回来。

直播页：

| 形态 | 布局 |
|---|---|
| 手机 | AppBar（返回 / 电视直播 / 搜索 / 换源）+ 横向分区 chip + 4:3 台标卡片网格（`DramaSliverGrid` 同款 delegate），本地分页每批 60 |
| 平板 / 桌面 | 左侧分区竖排（窄栏）+ 右侧网格；窗口宽时卡片 4–6 列 |
| 电视 | 左分区（焦点列）+ 右频道**行列表**（台标 + 台名 + 正在播 + 进度细条），复用 `television_detail.dart` 的行焦点写法 |

卡片 = `LiveChannelTile`：台标（`LiveChannelLogo`，走 `DramaCover` 那套缓存链路但按比例完整显示）+
台名 + 当前节目（单行省略）+
进度细条（`now.start..now.end`）；`channel.epg == false` 或 `liveNow` 没有该 id → 后两行不画。
长按 / 「…」= 节目单；点击 = `_play`。

搜索：直播页右上角进现有 `SearchPage`，**限定当前 live 站源**；结果条目点击若 `dramaId`
命中已知频道则直接 `_play`，否则走详情页（那是普通剧集）。

### 5.7 节目单面板

- 手机底部 sheet、桌面/电视 dialog。打开时 `livePrograms([id], 今天0点, 明天24点)` 一次拿两天，
  内存缓存到 `end` 过期；切「明天」不再请求。
- 当前节目高亮 + 进度；自动滚到当前节目。
- 空（map 里没该 id）：一句「节目单暂缺」，不弹空列表。
- **不响应点击**（无回看）。

---

## 6. EPG 数据（模块仓库，zhibo 2.0）

- `epg.py`：拉公开 EPG（51zmt XMLTV / epg.pw / iptv-org），用 `norm_name()` 对齐到频道 id，
  只留今天 + 明天。
- `epg.json`：`{ "generated": "...", "channels": { "<id>": [[startMs, 分钟, 标题, 简介?], …] } }`，
  分钟为正整数、单档上限 24h、简介截 80 字。**量级：886 × 2 天 × 20–30 档 ≈ 4–5 万条**，
  目标 ≤ 800KB；超了按分区拆 `epg-ys.json` 等，模块按分区只拉一份。
- GitHub Action 每 3 小时刷新，失败保留旧文件。
- 模块 `liveNow/livePrograms` 首次调用拉取并驻留进程内（goja 解析一次），`liveNow` 按请求现算。
- 老 App 兼容：`channels.json` 照常发布。

---

## 7. 兼容矩阵

| 场景 | 行为 |
|---|---|
| 没有 live 模块 | 无入口条；伪剧集路径原样可用 |
| 有 live 模块（新 App） | 有入口条；发现页里 live 站源的原目录仍在（是否隐藏留 P3） |
| 多个 live 站源 | 直播页内换源（`pickSource` 之外单独一个只列 live 源的选择器，不改动当前全局站源） |
| 老 App + api 3 模块 | 商店不可见；手工装报版本不支持 |
| 开了电视原生页的用户 | 直播自动走 Flutter 播放页（§5.5），其它内容不受影响 |
| 无痕模式 | 频道列表/EPG 请求带 `incognito`（`_call` 已统一注入），不落最近观看 |

---

## 8. 分期

| 阶段 | 内容 | 产出可验证点 | 估时 |
|---|---|---|---|
| **P1** | Go 能力 + 4 动作 + 校验/分批；Dart 模型/仓储/超时档；直播页四形态；入口条；电视快捷按钮；`_play` 含失败态；左右换台；原生页排除 live；zhibo 2.0（`liveCategories/liveChannels`，`epg:false`） | 不装 EPG 也能完整用：入口 → 列表 → 起播 → 换台 → 返回 | 3 天 |
| **P2** | `epg.py` + Action + `epg.json`；`liveNow` 批量接入列表；节目单面板；`livePrograms` | 卡片显示正在播；面板可开 | 2 天 |
| **P3** | 收藏 / 最近观看（`users/<id>/live.json`，进 `SyncSnapshot` 与备份清单）；跨源合并同一频道；节目提醒 | — | 2 天 |
| **P4** | 数字键跳台；桌面/平板打磨；空态与错误态 | — | 1 天 |

---

## 9. 改动清单

**Go**
- [ ] `module_loader.go`：`moduleAPIVersion = 3`，`"live"` 能力
- [ ] `provider_registry.go`：4 个 struct + 2 个接口
- [ ] `module_capabilities.go`：4 个 `jsProvider` 方法
- [ ] `app_source_list.go`：`Live`
- [ ] `app_runtime.go`：`nativeInput` 字段 + 4 个 case
- [ ] `app_live.go`：分批、校验、合并并发
- [ ] `native/module_example/jsexample`：加 `live` 示例（`api: 3`），供 `module_script_test.go` 跑

**Dart**
- [ ] `models.dart`：3 个模型 + `SourceSite.live`
- [ ] `core_bridge.dart`：4 个仓储方法、3 个动作集合、12s 超时档
- [ ] `source_catalog.dart`：透传
- [ ] `playback_session.dart`：`switchLive(Drama next)`（照 `_switchSeason` 写，去掉季 / 续播 / saveProgress）
- [ ] `ui/player/playback_handle.dart`：`neighbors`（`LiveNeighbors?`，默认 null）
- [ ] `ui/player/player_input.dart`：`onSwitchChannel`，直播下左右 / PageUp·Down 转换台
- [ ] `ui/player/television_player_page.dart`：左右换台、菜单 = 节目单、原生页排除 live
- [ ] `ui/live/live_page.dart`、`live_channel_tile.dart`、`live_program_sheet.dart`、`live_playback.dart`（`_play` 与 `LiveNeighbors`）
- [ ] `ui/explore/explore_page.dart`：入口条（`_grid` 内）
- [ ] `ui/shell/app_shell.dart`：电视头部「直播」按钮（不碰 `AppTab`）
- [ ] `app_language_en.dart`：新文案

**测试**
- [ ] `native/core/app_live_test.go`：分批、`dramaId` 校验、坏节目丢弃、并发合并（用 jsexample 的 live 导出）
- [ ] `test/live_models_test.dart`：模型解析、`contains` 边界、无 EPG 形态
- [ ] `test/playback_session_test.dart`：`switchLive` 成功换台 / 失败保持原台 / 重入
- UI 不写单测，实机确认（仓库约定）。

**模块侧（zhibo 2.0）**
- [ ] `manifest.json`：`api: 3`、`capabilities: ["live"]`
- [ ] `main.js`：4 个导出；`dramaId = host.dramaId(id)`
- [ ] 自检脚本（契约 1）
- [ ] `epg.py` / `epg.json` / Action（P2）
- [ ] 索引条目 + `check_module.py` 的 `API_VERSIONS`

---

## 10. 风险

1. **EPG 覆盖率低**：地方台多数没有。UI 必须有「只有台名」的形态，不能留空行。
2. **EPG 体积与 goja 解析**：4–5 万条按分区拆文件，模块解析一次驻留；App 12s 超时先出无 EPG 形态。
3. **api 3 的沟通成本**：模块仓库 README 要写明「老 App 商店看不到 api 3 模块，不是被下架」。
4. **换台竞态**：连按左右。UI 防抖 300ms + 会话 `_generation` ticket；失败保持原台。
5. **直播源地域性**：本机探活不等于用户可播（已踩过）。失败面板已有「换一条线路」兜底。
6. **入口条被忽略**：电视头部加按钮；入口条写「正在播：X」。
7. **`nativeTelevisionPage` 默认关但有人开**：必须做 §5.5，否则这批用户的换台/换线全失效。

---

## 11. 待拍板（只剩 3 个）

1. 直播页内「换源」是否要**独立于全局站源**（建议独立：看直播不应把发现页的站源也切走）。
2. 发现页里 live 站源的原目录是否隐藏（建议 P3 再隐藏，先观察）。
3. P3 的收藏是否进「追剧」页（建议不进，只在直播页顶部一排「我的频道」）。

---

## 12. 相对上一稿的修正

| 上一稿 | 问题 | 本稿 |
|---|---|---|
| `detailId` 原样透传、App 不拼前缀 | 没定义格式；`nativeDetail` 强制 `<source>:<id>` | 明确 `dramaId = host.dramaId(sourceId)`，Go 侧校验前缀 |
| 合成 detail + `videoUrl: ''` | `resolve` 用 `episode.raw`，只对 zhibo 碰巧成立 | 先 `repository.detail()`，用返回值开会话 |
| 电视上下键换台 | 与行间导航 / 桌面音量键冲突 | 左右键（直播下 seek 已短路，是死键） |
| 未提原生页 | `NativePlaybackActivity` 绕过会话 | 直播不进原生页（一行） |
| Go 侧三层 TTL 缓存 | 热更延迟；`liveNow` 60s 跨节目边界 | 不做 TTL，交给模块；`liveNow` 现算 |
| 统一 70s 超时 | 首开被 EPG 拖住 | 四个动作单独 12s |
| 测试放 Dart 测 Go 缓存 | 测不到 | Go 测试进 `native/core` |
| `isNewerModuleVersion` | 不存在；索引与云更新比较规则不同 | 改正并分开说明 |
| 老 App 兼容只写「商店过滤」 | 漏了 `channels.json` 热更依赖 | 加进发布清单 |
| 上下文里「时移 / 回看」 | 与需求冲突 | 明确不做，左右键换台 |
## 13. 实现记录（与本文的差异）

落地时间：2026-12-12。App `dddd82f`（2.0.7+129）、模块 `zhibo` `c8dad0b`（v2.0.0）、
索引 `cb86c4e`。`go test ./core`、`dart analyze --fatal-infos`、`flutter test`（382 条）全绿。

**按本文原样做的**
- 能力 `live`（api 3）+ 四个导出 + Go 侧校验/分批/清洗（`provider_live.go`、`app_live.go`）。
- 起播先 `repository.detail()` 再开会话；失败留在列表。
- 电视左右键换台、菜单键节目单、直播不进 `NativePlaybackActivity`。
- 节目单面板（今天/明天）、`epg.py` + 每 3 小时 Action、`epg.json` 结构。
- 收藏 + 最近观看落 `users/<id>/live.json`，进 `SyncSnapshot`，收藏带墓碑。

**与本文不同的地方（都是实现时发现更合适的做法）**
1. **类型和接口放新文件 `provider_live.go`**，没有塞进 `provider_registry.go`（本文 §10 写的是后者）。
2. **不做跨请求 single-flight**。同一 `(source, category)` 的并发请求没有合并：模块自己进程内缓存，
   App 也只在切分区时请求一次，再叠一层只会增加失效逻辑。请求内仍按 120/批、4 并发切分。
3. **换台防抖放在会话层**（`PlaybackSession.switchLive` 里 300ms + `_advancingLive` 重入保护），
   不是 UI 层。这样电视按键、桌面按键、`onSwitchChannel` 三条入口共用一套，不用每页写 Timer。
4. **控件可见时左右键不换台**。本文写「两种可见性下都换」，实现改成：控件收起时左右换台，
   展开时左右仍走行内焦点移动——否则遥控器打不开下面的按钮。
5. **`liveChannels` 一次返回整个分区**（不做分页）：App 本地网格滚动，实测 ysj 分区 279 条
   约 40KB，够用；分页会把「换台顺序」弄复杂。
6. **`epg` 字段恒为 true**（乐观）。`liveChannels` 不触发 `epg.json` 拉取，只有 `liveNow`/
   `livePrograms` 才拉；没有节目单时返回空 map，UI 自然降级。
7. **EPG 源是 51zmt 两个文件**：`e.xml.gz`（大陆 76 台）+ `e2.xml.gz`（港澳台/国际 220 台）。
   实测覆盖 109/886 个频道、1078 条节目、106KB。地方台与影视轮播没有 EPG，符合预期。
8. **数字键跳台没做**：模块没给 `number`（CCTV 台号还没解析出来），做了也是死代码。
9. **搜索入口没加到直播页**：现有搜索页是单源作用域，直播页换源不改全局站源；两套源状态容易打架，
   留到 P4 之后单独设计。
10. **索引仓库要自带校验器**：上游 `guoapp-modules/.github` 的 `check_module.py` 只认 api 1/2，
    索引 workflow 会因此把 api 3 模块踢掉。已在 `zhao-zg/index` 放了一份 `scripts/check_module.py`
    （`API_VERSIONS = (1, 2, 3)`），并把「自有模块」那一步改用它。

**待实机确认**
- 手机 / 平板 / 电视的入口条与直播页布局；电视左右换台与焦点；节目单面板滚动到当前节目。
- 真实网络下 `liveNow` 的 12s 超时是否够用（首次要拉 106KB 的 `epg.json`）。
- 收藏 / 最近观看在 WebDAV 双向同步后是否按预期合并（已用单测覆盖墓碑逻辑）。

## 14. 电视端交互重构（2.0.7+133）

数据链路与 api 3 契约不变；电视端直播页重做成三栏（分区 / 频道 / 节目单），
播放页补上换台面板、频道提示、节目单面板与收藏入口。细节见
`doc/tv-live-redesign.md`。

同一版本起，直播站源（zhibo）改为随安装包内置：构建流程从 `zhao-zg/zhibo` 取
`manifest.json` 与 `main.js` 打进包内，首次启动自动安装；模块商店与云更新仍可覆盖为新版本。

入口也统一了：手机 / 平板 / 桌面在一级页面顶栏点「电视直播」小按钮进入，不切换当前站源，
返回回到点进去时的页面与站源；发现页原来只在直播站源下出现的大入口条已移除，电视继续用头部按钮。

