# 直播页 + EPG 设计方案

状态：设计稿（未实现）。目标版本待定，动工前先确认文末「待定问题」。

## 1. 为什么现在做

现在直播是「伪剧集」：模块把一个频道映射成一部只有一集的剧，借用发现页浏览、借用详情页起播。
能用，但有四个结构性缺陷：

1. **没有入口**：频道混在影视目录里，用户得先选中直播站源，再从「发现」里翻。电视端尤其难找。
2. **没有节目单**：用户看不到「现在播什么、接下来播什么」，只能点进去看，这在电视端是刚需。
3. **语义错位**：详情页、历史、收藏、追剧这些点播概念对频道都不成立（+128 已经用 `mediaType: live`
   把详情页、续播、进度条、历史这些坑补掉了，但「伪剧集」的壳还在）。
4. **不好扩展**：收藏频道、预约提醒、多源同频道合并、EPG 搜索，都无处安放。

`mediaType: live` 那一版已经把播放链路打通了（起播、换线、失败面板、进度条隐藏）。
这一版只解决「入口 + 节目单」，**播放器不用再改**。

## 2. 现状盘点（已核实）

| 层 | 现状 |
|---|---|
| 模块能力 | `moduleCapabilityTypes`（`native/core/module_loader.go:33`）12 种，无 live |
| 模块接口 | `api` 1~2（`moduleAPIVersion = 2`）；索引 `usable()` 要求 `api ≤ 当前上限` |
| 模块校验 | `check_module.py` 的 `API_VERSIONS = (1, 2)`，加能力必须同步 |
| JS 能力落地 | 每种能力是一个 Go 接口，`jsProvider` 在 `module_capabilities.go` 里用 `p.call(ctx, "导出名", …)` 转过去 |
| 站源能力下发 | `nativeSourceInfo`（`app_source_list.go`）按接口断言序列化成 `search/recommendations/danmaku/…`，Dart 侧 `SourceSite.fromJson` 读 |
| Tab | `AppTab` 四个（发现/追剧/历史/我的），**本方案不改**；直播从发现页的入口条进入 |
| 播放 | `PlaybackSession` 已认 `Episode.live`：不续播、不记历史、seek 短路、进度条换「直播」角标 |
| 直播模块 | `zhibo` 1.1.3：886 频道 / 1706 线路 / 1355 条实测可播，`resolveMedia` 返回 1 主 + 最多 3 备 |
| EPG | **没有**。频道清单里只有台名和线路，没有节目数据 |

## 3. 目标与非目标

**目标**
- 独立直播页，从发现页的入口条进入（**不新增导航 tab**，不动 `AppTab` 与底栏/侧栏）。
- 频道列表带「正在播 / 接下来」，点开即播（一次点击，不分详情页）。
- 单频道节目单面板：今天/明天时间轴，正在播高亮。
- 手机、平板、电视、桌面四端都能用；电视端遥控可达。
- 老模块（无 live 能力）继续走现有伪剧集路径，不回归。

**非目标（本版不做）**
- 预约提醒推送（P3）。
- 节目单搜索、按节目找频道（P3）。
- 录播 / 时移 / 回看。
- 自定义频道源（用户自己贴 m3u）：属于模块侧，不在 App。

## 4. 接口设计

### 4.1 能力名与版本

新增能力 `live`，`moduleAPIVersion` 升到 **3**。

```
manifest: { "api": 3, "capabilities": ["live"] }
```

- 老 App（上限 2）在**模块商店里看不到** api 3 模块（`parseModuleIndex` 用 `usable()` 静默过滤，
  `module_index.go:90`），不会报错也不会装坏；从仓库地址手工安装则会明确报
  「模块接口版本为 3，当前应用支持 1~2」（`parseModuleManifest`）。
- 新 App 仍能吃 api 1/2 模块。**api 3 只是给要 live 能力的模块用**，普通影视模块不用改。
- 注意：`check_module.py` 的 `API_VERSIONS` 必须同步成 `(1, 2, 3)`，否则模块仓库 CI 会拦。

### 4.2 模块导出（JS 侧）

只在声明了 `live` 时检查/调用，三个只读方法：

```js
// 分区（央卫视 / 地方台 / 港澳台 / 影视 …），数组顺序即展示顺序
liveCategories() -> [{ id, name }]

// 频道列表；category 为空表示全部
liveChannels(category) -> [{
  id,            // 频道稳定 id（同一频道跨版本不变，用于收藏/预约）
  name,          // 展示名，App 不再二次清洗
  logo,          // 台标 URL，可空
  group,         // 细分分组（省份 / 频道商），可空
  number,        // 频道号，可空；有则按号排序
  lines,         // 候选线路条数，仅用于展示「N 线路」
}]

// 节目单；from/to 是毫秒时间戳（闭区间），返回按 start 升序
livePrograms(channelId, from, to) -> [{
  start,         // 毫秒
  end,           // 毫秒
  title,
  description,   // 可空
}]
```

播放仍走**现有** `detail(sourceId)` + `resolveMedia(task)`：`detail` 返回一个 `mediaType: "live"` 的
单章节，`resolveMedia` 返回主线路 + `variants`。这样：

- 模块不用重写播放逻辑（zhibo 现在这套已实测可用）；
- App 不用新增播放路径，直接复用 `PlaybackSession` 和 +128 的直播语义；
- `live` 能力只负责「列表 + 节目单」，职责单一。

### 4.3 Go 侧

```go
// provider_registry.go
type LiveProvider interface {
    LiveCategories(ctx context.Context) ([]LiveCategory, error)
    LiveChannels(ctx context.Context, category string) ([]LiveChannel, error)
}
type LiveEPG interface {
    LivePrograms(ctx context.Context, channelID string, from, to time.Time) ([]LiveProgram, error)
}
```

- `moduleCapabilityTypes` 增加 `"live": {LiveProvider, LiveEPG}`。
- `module_capabilities.go` 增加两个 `jsProvider` 方法，转发到 `liveCategories` / `liveChannels` /
  `livePrograms` 三个导出。
- `nativeSourceInfo` 增加 `Live bool`；`sourceList()` 里 `_, info.Live = providerAs[LiveProvider](p)`。
- 新增两个动作：`liveChannels`、`livePrograms`（`app_runtime.go` 的 switch），参数走 `nativeInput`。
- 缓存：频道列表按站源缓存 10 分钟（复用现有 read 缓存/`cacheGet`），节目单按 `(channelId, 日期)`
  缓存 30 分钟；不落盘（模块自己有 `host.cacheSet`，让模块决定）。

### 4.4 Dart 侧

```dart
// models.dart
class LiveChannel { id, source, name, logo, group, number, routes }
class LiveProgram { start, end, title, description;  bool contains(DateTime now) }

// core_bridge.dart / AppRepository
Future<List<LiveCategory>> liveCategories(String source);
Future<List<LiveChannel>> liveChannels(String source, {String category = ''});
Future<List<LiveProgram>> livePrograms(LiveChannel channel, {DateTime? from, DateTime? to});
```

`SourceSite` 增加 `live` 字段（`nativeSourceInfo` 对齐）。

## 5. EPG 数据从哪来

App 不直接对接 EPG 供应商，**EPG 跟频道清单一样是模块的数据文件**，理由：

- 数据形态、（地域）可用性、失效节奏都和频道清单一样，走同一套「模块热更、不升版本」的流程；
- 不同站源可以有自己的 EPG 来源，App 不需要知道；
- App 端只认 `livePrograms()` 一个出口，换供应商零成本。

落地方案（zhibo 2.0）：

1. 新增 `epg.py`：拉公开 EPG（如 `epg.51zmt.top:8000` 的 XMLTV、`epg.pw` 的 JSON、港澳台的
   iptv-org EPG），按频道名 `norm_name()` 对齐到 `channels.json` 的频道 id，只保留**今天 + 明天**。
2. 产出 `epg.json`，结构按频道 id 压平，省体积：

   ```json
   { "generated": "...", "channels": { "live_92a71380": [[1765..., 30, "新闻联播", "…"], …] } }
   ```

   用 `[startMs, 分钟数, 标题, 简介?]` 的数组形式，比对象数组小 3~4 倍。
3. 体积控制：只留 48 小时、简介截断 80 字。目标 **≤ 800KB**（gzip 后约 200KB）。超过就按分区拆文件
   `epg-ys.json` / `epg-df.json` …，模块按当前分区只拉一份。
4. 刷新节奏：GitHub Action 每 3 小时跑一次（EPG 变动比线路快，但不需要更密），失败保留旧文件。
5. 模块侧：`livePrograms()` 首次调用时拉 `epg.json` 并缓存在进程内，切分区不重复拉。

没有 EPG 的频道（地方台多数没有）：`livePrograms` 返回空数组，UI 显示「节目单暂缺」，
列表卡片只显示台名，不显示「正在播」。

## 6. UI 设计

**不新增导航 tab**。直播是页面级入口，从「发现」进，返回即回发现，不动 `AppTab` 与底栏/侧栏。

### 6.1 入口

发现页顶部、站源栏下方加一个**直播入口条**（只在有 live 站源时出现，最多一行高）：

```
┌─────────────────────────────────────┐
│ [📺] 直播频道   886 个台 · 现在播：    ›│
│      新闻联播                        │
└─────────────────────────────────────┘
```

- 点击 `openPage(...)` 推一个全屏 `LivePage`（和搜索结果、详情页同级，复用现有路由）。
- 入口条内容：当前分区台数 + 「正在播」节目名（有 EPG 时）。没有 EPG 就只显示台数。
- 电视端：发现页第一行就是它，遥控方向键第一下落在入口条上；另外在电视头部 tab 行右侧加一个
  「直播」按钮（不是 tab，不参与 `_tabs` 过滤），作为快捷入口。
- 桌面/平板：入口条同样在发现页顶部，也可以放在侧栏「发现」项旁边，但**不进 tab 枚举**。

### 6.2 手机

```
┌─────────────────────────────┐
│ ← 直播            [搜索] [源▾]│   ← 独立页，AppBar 返回
│ [央卫视][地方台][港澳台][影视]│   ← 分区 chip，横向滚动
│                             │
│ 最近观看                     │   ← 有记录才显示，最多 6 个
│ [CCTV-1][湖南卫视][…]        │
│                             │
│ 正在播                       │
│ ┌──────┐ ┌──────┐ ┌──────┐  │
│ │台标  │ │台标  │ │台标  │  │   ← 2:3 卡片，沿用 DramaTile 视觉
│ │CCTV-1│ │CCTV-2│ │湖南  │  │
│ │新闻联播││第一时间││…    │  │   ← 当前节目名，单行省略
│ │▓▓▓░░ │ │▓░░░░ │ │…    │  │   ← 节目进度细条（无 EPG 不画）
│ └──────┘ └──────┘ └──────┘  │
└─────────────────────────────┘
```

- **点卡片 = 立刻起播**（不做详情页，和电视逻辑一致）。起播用「合成 Drama」：
  `Drama(id: 'zhibo:<channelId>', title: 频道名, cover: 台标, episodes: 0)` + 一个
  `mediaType: live` 的 `Episode`，直接开 `PlaybackSession`。
- 卡片右上角「…」或长按 → 节目单面板（6.4）。
- 频道数多（886 个）→ 分区内按 `number`（有则）→ 台名排序；每屏 60 个分页或懒加载网格。
- 搜索：复用搜索页，走后端 `search`（模块已有），结果里的直播条目点击直接起播（`mediaType` 判断）。

### 6.3 电视

电视端顶部仍是原来的 tab 行（发现/追剧/历史/我的）+ 右侧「直播」快捷按钮。直播页内部用左分区、
右频道列表：

```
┌──────────┬──────────────────────────────┐
│ 央卫视 ▸ │ [台标] CCTV-1  新闻联播       │
│ 地方台   │        19:00-19:30  ▓▓▓░░     │
│ 港澳台   │        接下来 焦点访谈         │
│ 影视     │ ─────────────────────────────│
│          │ [台标] CCTV-2  第一时间       │
│          │ …                            │
└──────────┴──────────────────────────────┘
```

- 左侧分区竖排 + 右侧频道列表（复用 `television_detail.dart` 的 Focus 行走逻辑）。
- 焦点在频道行上时，右侧显示该频道「现在 / 接下来」。
- 确认键 = 起播；菜单键 / 长按 = 节目单对话框。
- 首帧不预取 EPG 全量，只拉当前分区的节目单（模块接口已按频道查询，App 按可见频道批量请求即可）。

### 6.4 节目单面板

```
┌────────────────────────────────────┐
│ CCTV-1                      [关闭] │
│ 今天 12-11          明天 12-12 ›   │
│ 09:00 朝闻天下                      │
│ 12:00 新闻30分                      │
│ ▶ 19:00 新闻联播        正在播  ▓▓░ │   ← 高亮 + 进度
│ 19:30 焦点访谈                      │
│ 20:00 电视剧：…                     │
└────────────────────────────────────┘
```

- 弹出方式：手机底部 sheet、桌面 dialog、电视 dialog。
- 当前节目置顶滚动到可见位置，并在时间轴上有进度条。
- 只做展示，点击节目**不做回看**（没有时移），最多 P3 做「提醒」。
- 「节目单暂缺」时给一句说明，不弹空面板。

## 7. 播放复用（关键取舍）

不新增 `LivePlayerPage`。起播走「合成 Drama + 单集」：

```dart
final drama = Drama(id: '${channel.source}:${channel.id}', source: channel.source,
                    title: channel.name, cover: channel.logo);
final detail = DramaDetail(drama, [Episode({
  'id': '${channel.id}:L0E0', 'title': '直播',
  'videoUrl': '',            // 真正地址由 detail()/resolveMedia() 取
  'currentEpisode': 1, 'mediaType': 'live',
})]);
```

好处：+128 的直播语义（不续播、不记历史、无进度条、换线按钮）**直接生效**，播放器、弹幕、
后台播放、投屏、电视原生页全部零改动。

代价：`PlaybackSession` 仍假设「有章节」，所以模块必须保留 `detail()` 返回单章节 —— 这本来就是现状。

## 8. 兼容与迁移

| 场景 | 行为 |
|---|---|
| 只有老模块（api ≤2，无 live） | 发现页不出现直播入口条，继续走伪剧集路径（现状） |
| 有 api 3 live 模块 | 出现入口条；伪剧集条目仍在发现页可见（可后续在目录里隐藏 live 源） |
| 同时有多源支持 live | 直播页内按站源切换（复用 `SourceBar`）；P3 再做跨源合并同一频道 |
| 老 App 遇到 api 3 模块 | 索引层静默过滤（商店看不到）+ 手工安装时报版本不支持 |

发布顺序：**先发 App（api 3 + 直播页），再发 zhibo 2.0（api 3）**。反过来的话老 App 直接装不上模块。

## 9. 分阶段

| 阶段 | 内容 | 预估 |
|---|---|---|
| P1 | 能力 `live` 打通（Go 接口 + 动作 + 源能力下发）、Dart 模型与仓储、直播页（手机/电视两套）、发现页入口条、点播可用、无 EPG | 2 天 |
| P2 | EPG 数据管道（`epg.py` + Action）、卡片「正在播/接下来」、节目单面板 | 2 天 |
| P3 | 收藏频道、最近观看、跨源合并、节目提醒（本地通知） | 2 天 |
| P4 | 桌面/平板布局打磨、搜索聚合进直播、空态与错误态 | 1 天 |

P1 上线即可用（就是现在的能力，但入口和列表正确）；EPG 是可独立发版的增量。

## 10. 改动清单（实现时照这个走）

**Go（native/core）**
- `module_loader.go`：`moduleAPIVersion` 2 → 3；`moduleCapabilityTypes["live"] = {LiveProvider, LiveEPG}`。
- `provider_registry.go`：新增 `LiveCategory / LiveChannel / LiveProgram` 类型与两个接口。
- `module_capabilities.go`：`jsProvider` 补 `LiveCategories / LiveChannels / LivePrograms`（`p.call`）。
- `app_source_list.go`：`nativeSourceInfo.Live` + 断言。
- `app_runtime.go`：新增 `case "liveChannels", "livePrograms"`。
- 新增 `app_live.go`：结果整形 + 进程内缓存（频道 10 分钟 / 节目 30 分钟）。

**Dart（lib）**
- `models.dart`：`LiveChannel`、`LiveProgram`、`SourceSite.live`。
- `core_bridge.dart`：`liveCategories/liveChannels/livePrograms`；动作名加进 `_browseActions`、
  `_sourceTimeoutActions`、`_cancellableReadActions`。
- `source_catalog.dart`：透传到仓储（和 `recommendations` 一个写法）。
- 新增 `ui/live/live_page.dart`（手机/平板/桌面/电视四套布局）、`ui/live/live_program_sheet.dart`、
  `ui/live/live_channel_tile.dart`。
- `ui/explore/explore_page.dart`：顶部加直播入口条（`SourceSite.live` 存在时），点击 `openPage` 推直播页。
- `ui/shell/app_shell.dart`：**只加电视头部的「直播」快捷按钮**（不碰 `AppTab` 枚举、不碰 `_tabs`/`_root`）。
- `app_language_en.dart`：新文案（直播、节目单、正在播、接下来、节目单暂缺…）。

**模块侧（zhibo 2.0）**
- `manifest.json`：`api: 3`、`capabilities: ["live"]`。
- `main.js`：新增 `liveCategories/liveChannels/livePrograms` 三个导出，复用现有 `channels.json` 解析。
- 新增 `epg.py` + `epg.json` + 每 3 小时的 Action。
- 索引与 `check_module.py` 的 `API_VERSIONS` 同步。

**说明**：本方案**不新增 `AppTab`**，所以 `app_shell.dart` 的 `_tabs` / `_root` / 电视头部 switch
都不用动；只加一个电视头部的快捷按钮。直播页走 `openPage()` 的普通路由。

## 11. 风险

1. **EPG 覆盖率**：地方台基本没有 EPG，中央/卫视覆盖较好。UI 必须有「无节目单」的降级态，
   不能出现空白卡片。
2. **数据体积**：886 频道 × 48 小时 ≈ 3 万条。压平 + 截断 + 按分区拆文件，目标单次 ≤ 800KB；
   超了宁可只留 24 小时。
3. **api 3 的连锁反应**：模块仓库 CI（`check_module.py`）、索引、第三方模块作者都要知道
   新能力；普通影视模块**不要**跟风升 api，保持 1/2。
4. **直播源地域性**：已有教训（本机连不上 `ottrrs` 不等于用户播不了），频道保留策略沿用
   probe.py 现有规则。
5. **首次进直播页的等待**：频道列表本来是秒开（模块进程内缓存），EPG 会引入一次网络；
   EPG 必须**异步、不阻塞**频道列表渲染。
6. **没有 tab 的发现性**：入口条是唯一入口，容易被忽略。需要在入口条上写清「现在播：X」，
   并在电视端补充快捷按钮。

## 12. 待定问题

1. 入口条放在发现页顶部还是站源栏上方？是否需要「常驻 + 可关闭」？
2. `number` 排序与「卫视知名度」排序谁优先？现模块内部已有知名度表，暂定模块出什么顺序 App 就用什么。
3. 无 EPG 的频道，卡片是否显示「直播中」占位？
4. 收藏频道要不要进「追剧」页，还是只在直播页里单独一排？
5. 多源同一频道（CCTV-1 在两个源都有）要不要在 P1 就合并？倾向 P3 再说，先保证单源正确。
