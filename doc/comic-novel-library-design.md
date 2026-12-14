# 漫画 / 小说 / 书架能力 设计方案

状态：**设计稿（未实现）**。落地时与本文的差异记在 §11。

约束（已定，不再讨论）：

- **不新增导航 tab**。漫画/小说是详情页与搜索结果的一种「内容种类」，书架复用「追剧」页的形态。
- **不内置漫画/小说站源**。宿主只提供能力，源由模块提供（本体内置源与 `guoapp-modules` 组织均不变）。
- 宿主不转存、不分发内容，只做「浏览器」角色（与 Mihon / Kotatsu 的定位一致）。
- 一个模块只属于一种内容种类：`video` / `comic` / `novel`；`library` 是正交能力，可与任一组合。

---

## 0. 一页纸

| 问题 | 结论 |
|---|---|
| 现状 | 完全无此能力；31 个声明 `comic`/`novel`/`library` 的模块因能力名不在白名单而**直接加载失败**（`module_loader.go:203`） |
| 缺口 | 3 个能力名 + 4 个导出 + 2 个阅读器 + 1 个书架页；`Task`/`Chapter.pageUrl`/`Drama` 别名等底层**已具备** |
| 契约 | `comicPages(task) → {pages:[{url,referer?}]}`、`novelText(task) → {title,paragraphs,nextId?,prevId?}`、`libraryItems(kind,page) → {items,hasMore}`、`libraryWrite(kind,drama,add) → {ok}` |
| 通道 | 新增 6 个 action：`comicPages` / `novelText` / `libraryKinds` / `libraryItems` / `libraryWrite` / `comicImage` |
| 图片 | **一律过宿主代理**（带每页 referer），Dart 不直连；磁盘 LRU 256MB / 2000 张，与封面缓存同策略 |
| 进度 | `(用户, workId, chapterId) → {page, offset}`；复用 `watch_history` + `follow_state` 的追更语义 |
| 离线 | 单位是「章」：漫画 = 章目录 + 页图；小说 = 章文本 JSON |
| 收益面 | 21 漫画 + 7 小说 + 8 书架（其中 3 个是**视频**模块的收藏/演员/预约，顺带补上） |
| 风险 | 17/31 是成人内容 → 默认隐藏 + 二次确认；侵权风险按 legado 被清空、Kotatsu 停更的既有教训，只做能力不做内容 |

---

## 1. 现状核实

| 项 | 位置 | 现状 |
|---|---|---|
| 能力白名单 | `native/core/module_loader.go:36-51` | 15 种，**无** `comic` / `novel` / `library` |
| 未知能力 | `module_loader.go:203-206` | `未知的模块能力 %q` → 整个模块拒绝加载 |
| API 范围 | `module_loader.go:24-25` | `moduleMinAPIVersion = 1` / `moduleAPIVersion = 3` |
| 能力接口实现样板 | `native/core/provider_live.go:41-49` + `module_capabilities.go:171-189` | 声明 Go 接口 + `jsProvider` 逐方法 `p.call` 转调，可直接照抄 |
| JS 调用 | `module_script.go:279` `call`；`:273` `resolveMedia` 传 `task` | 单参数 `task` 对象，正是模块期望的形状 |
| `Task` | `native/core/models.go:101-110` | 已含 `dramaId` / `dramaTitle` / `chapter` / `index` / `total`，**零改动** |
| `Chapter` | `models.go:69-81` | 已含 `pageUrl` / `referer`，漫画/小说模块正是用这两个字段 |
| `Drama` | `models.go:9-57` | 已含 `name`/`desc`/`intro`/`coverUrl`/`totalEpisode`/`episodeCount`/`channelName`/`categoryName` 别名，兼容模块返回 |
| 能力下发 | `app_source_list.go` `sourceList()` → `lib/source_modules.dart:45,64` | `capabilities` 只透传成字符串列表，无任何语义 |
| Dart 模型 | `lib/models.dart:182/334/387` | `Drama` / `Episode(raw)` / `DramaDetail(chapters→Episode)`，`episode.raw` 保留未知字段（`pageUrl` 可原生往返） |
| 动作分发 | `native/core/app_runtime.go:594` `case "detail":` | 新增 action 挂这里 |
| 追剧/追更 | `lib/follow_state.dart:6`、`follow_updater.dart`、`watch_history.dart` | 已有 `knownEpisodes`/`readEpisodes`/`seriesSeasons`，书架可复用 |
| 图片代理约定 | `native/core/ui_server.go:21` | 已识别 `/api/ui/image?url=` 形式，代理实现待落到 Go 侧 |
| host API 覆盖 | `module_host.go:70-289`、`module_script.go:390-514` | 31 个模块只缺 `host.settings`（4 个模块用，且都写了默认值兜底） |
| 模块分级 | manifest `adult` | 已有字段与用户权限体系，直接复用 |

---

## 2. 参考项目与可借鉴结论

| 项目 | 定位 | 值得抄的做法 |
|---|---|---|
| [mihonapp/mihon](https://github.com/mihonapp/mihon)（Tachiyomi 继任，Apache-2.0） | 只做阅读器、零内容托管 | Source API 四段式（目录 → 详情 → 页列表）；library = 收藏 + 分类 + 自动更新；阅读器多模式可配；按「章」下载 |
| [KotatsuApp/Kotatsu](https://github.com/KotatsuApp/Kotatsu) | 1200+ 源，parser 独立仓库 | **源与渲染彻底分离**（`kotatsu-parsers` 独立）；favorites 分类；webtoon 专用阅读模式；CBZ 离线；已停更（2025 公告）→ 抄设计不抄余量 |
| [gedoor/legado](https://github.com/gedoor/legado) | 小说阅读器 + 书源规则 | 书源规则化、正文分章缓存、翻页/上下滚动双模式、进度按章记、听书；仓库因侵权公告已清空 → 合规红线要前置 |
| [Kareadita/Kavita](https://github.com/Kareadita/Kavita) / [gotson/komga](https://github.com/gotson/komga) | 自建漫画/书库 | `series → chapter → page` 三层、**进度按用户**、OPDS 只读接口 |
| [Aidoku/Aidoku](https://github.com/Aidoku/Aidoku) | iOS 阅读器 + WASM 源 | `Manga` / `Chapter` / `Page` 三型最小化，源只返回数据不碰 UI |

**共同最佳实践（本方案的骨架）**

1. **内容种类与站点能力正交**：`kind` 决定用哪个阅读器，`capabilities` 决定能调哪些导出，两者不混。
2. **三层模型**：`Work → Chapter → Content`，阅读器只消费 `Content`（图片数组 / 段落数组），与来源解耦。
3. **图必须经宿主代理**：原站 `Referer` 校验、防盗链、Cookie 都在宿主侧统一处理（manhuagui 无 Referer 直接 403 就是活例）。
4. **进度是三元组**：`(workId, chapterId, 页/字符偏移)`，不能只存集数；改字号/改宽度不能让进度漂移（小说用字符偏移，漫画用页码）。
5. **离线单位是章**：队列、失败重试、空间统计都以章为粒度。
6. **书架 = 本地 + 远端**：本地关注负责「追更提醒」，远端 `libraryKinds` 负责「站点收藏同步」，后者只读优先。
7. **分级前置**：成人源默认不可见，打开需二次确认，且能在设置里一键关闭。

---

## 3. 契约（宿主 ↔ 模块）

### 3.1 manifest 新增字段

```jsonc
{
  "comic": true,                          // 内容种类：漫画（与 novel 互斥）
  "novel": true,                          // 内容种类：小说（与 comic 互斥）
  "libraryKinds": [                       // 正交能力：收藏/书架分类
    { "id": "favorites", "name": "收藏", "style": "cover" }   // style: cover | avatar
  ],
  "capabilities": ["search", "comic", "library"]
}
```

校验（`module_loader.go`）：

- `comic` 与 `novel` 同时为 true → 拒绝加载。
- 声明了 `comic`/`novel` 但 `capabilities` 未同时声明同名能力 → 拒绝（与 `searchCategories` 需 `search` 的既有校验同构）。
- `libraryKinds` 需要 `library` 能力；`id` 走 `moduleIDPattern` 同款标识符校验；`style` 只允许 `cover` / `avatar`，缺省 `cover`；`id` 去重。
- **不提升 `moduleAPIVersion`**：模块侧仍是 `api: 1`，字段自描述即可。老 App 看到未知能力会整模块拒绝——这正是我们要的向后安全，无需版本协商。

### 3.2 Go 接口

```go
// provider_comic.go
type ComicPage struct {
    URL     string `json:"url"`
    Referer string `json:"referer,omitempty"`
}
type ComicPages struct{ Pages []ComicPage `json:"pages"` }

type ComicProvider interface {
    ComicPages(ctx context.Context, task Task) (ComicPages, error)
}

// provider_novel.go
type NovelChapter struct {
    Title      string   `json:"title"`
    Paragraphs []string `json:"paragraphs"`
    NextID     string   `json:"nextId,omitempty"`
    PrevID     string   `json:"prevId,omitempty"`
}

type NovelProvider interface {
    NovelText(ctx context.Context, task Task) (NovelChapter, error)
}

// provider_library.go
type LibraryKind struct {
    ID    string `json:"id"`
    Name  string `json:"name"`
    Style string `json:"style,omitempty"`
}
type LibraryPage struct {
    Items   []Drama `json:"items"`
    HasMore bool    `json:"hasMore"`
}

type LibraryProvider interface {
    LibraryKinds() []LibraryKind
    LibraryItems(ctx context.Context, kind string, page int) (LibraryPage, error)
    LibraryWrite(ctx context.Context, kind string, drama Drama, add bool) error
}
```

`jsProvider` 侧（`module_capabilities.go`）照 `LiveCategories` 的样子实现：

```go
func (p *jsProvider) ComicPages(ctx context.Context, task Task) (ComicPages, error) {
    page := ComicPages{}
    return page, p.call(ctx, "comicPages", &page, task)
}
```

`libraryWrite` 的错误语义要保留模块自带的标记（jmcomic 会 `error.notImplemented = true` 表示「本站收藏写入需浏览器验证，暂不支持」），宿主据此显示提示而不是报错。

### 3.3 三个真实模块的契约（已从源码核对）

| 导出 | 模块与位置 | 返回 |
|---|---|---|
| `comicPages(task)` | manhuagui `main.js:625` | `{pages:[{url, referer}]}`，`referer` 是该话页面地址，图片站 `us.hamreus.com` 不带就 403 |
| `novelText(task)` | xs99 `main.js:554` | `{title, paragraphs[], nextId?, prevId?}`，`nextId/prevId` 是 `host.chapterId(...)` 生成的**章 id**，阅读器按 id 而不是序号翻页 |
| `libraryItems(kind,page)` | jmcomic `main.js:1176` | `{items:[...], hasMore}`，`items` 是目录卡片同形状（`id`/`title`/`cover`/`sourceId`…） |
| `libraryWrite(kind,drama,add)` | jmcomic `main.js:1246` | `{ok:true}`；仅支持 `kind=favorites`，其它 kind 抛 `notImplemented` |

`task` 形状（`Task` 已完全对齐，零改动）：`{ dramaId: "<source>:<sourceId>", dramaTitle, index, total, chapter: { id, source, title, currentEpisode, pageUrl, referer } }`。漫画/小说模块用 `chapter.pageUrl` 或 `chapter.id` 反解站点 id，`task.index` 作为兜底序号。

### 3.4 与 `resolveMedia` 的互斥

漫画/小说模块的 `resolveMedia` 一律 `throw new Error("漫画模组不支援播放，請用漫畫閱讀器")`。因此：

- 详情页在 `kind != video` 时**不显示播放按钮**，改为「开始阅读」。
- `provider_media.go` 的 resolve 路径对 `kind != video` 直接返回 `ErrNotPlayable`，不要浪费一次 JS 调用。

---

## 4. 数据模型与通道

### 4.1 内容种类

`Drama` 增加 `Kind string json:"kind,omitempty"`（`video` 缺省）。取值由模块推导：`comic:true → comic`、`novel:true → novel`，随 `detail()` 一起下发；Dart 侧 `Drama.kind` 与 `SourceSite.kind` 同步。

`Episode` 不新增字段——漫画的 `pageUrl`、小说的页码都在 `episode.raw` 里原生往返（`models.dart:334` 的 `raw` 已保留整个 map）。

### 4.2 新增 action（`app_runtime.go:594` 的 switch）

| action | 入参 | 出参 |
|---|---|---|
| `comicPages` | `{drama, episode}` | `{pages:[{url, referer}]}` |
| `comicImage` | `{url, referer}` | 图片字节（走代理，带缓存） |
| `novelText` | `{drama, episode, index}` | `{title, paragraphs, nextId, prevId}` |
| `libraryKinds` | `{source}` | `[{id,name,style}]` |
| `libraryItems` | `{source, kind, page}` | `{items, hasMore}` |
| `libraryWrite` | `{source, kind, drama, add}` | `{ok}` / `{unsupported:true}` |

`comicImage` 必须复用 `allowedAddress`（`module_script.go:583`）与 `ProviderMaxBodyBytes`（`provider_host.go:378`，20MB）——图片也走同一套 SSRF 与体积限制，不允许绕过。

### 4.3 阅读进度

新增 `lib/reader_progress.dart`，按 `(user, dramaId)` 存 `{chapterId, index, page, offset, updatedAt}`：

- 漫画：`page`（0 基），`offset` 恒 0。
- 小说：`chapterId` + `offset`（字符偏移），改字号/行距后仍能定位。
- 复用现有 per-user 存储（`lib/local_store.dart`）与历史页（`lib/ui/history/history_page.dart`）。

---

## 5. UI

### 5.1 漫画阅读器 `lib/ui/reader/comic_reader_page.dart`

- 两种模式（设置项，默认自动：图宽/图高 > 2 判为条漫）：**分页**（左→右 / 右→左 / 双页横屏）与**条漫**（竖向连续）。
- 预取：当前页 ±3，同时在飞 ≤2；页图缓存命中直接上屏。
- 失败：单页重试一次，仍失败显示占位 + 「重试/换源」入口，不打断整章。
- 手势：单击切控件、上下滑切章（末页继续滑 → 下一章）、双指缩放、双击放大 2×。
- 电视：左右翻页、确认切控件、返回回详情；复用 `television_player_page.dart` 的按键分发风格。
- 章节结束页：`nextId`/目录序号取下一章，自动进入并落进度。

### 5.2 小说阅读器 `lib/ui/reader/novel_reader_page.dart`

- 分页算法：`TextPainter` + `LayoutBuilder` 切片，缓存每章的分页结果（按 `(字号, 行距, 宽, 高)` 作 key 失效）。
- 设置：字号 / 行距 / 页边距 / 背景（纸黄、护眼绿、夜间黑）/ 翻页动画（无、覆盖、滑动）。
- 进度：以字符偏移锚定，翻页时同步刷新；中途改设置不丢位置。
- 章节导航：目录侧栏（复用 `episode_grid.dart` 的网格）、上一章/下一章。
- 可选（P2 之后）：自动滚动、TTS（复用系统 TTS 接口）。

### 5.3 详情页分支 `lib/ui/detail/detail_page.dart`

- `kind == comic`：按钮「开始阅读 / 继续阅读（第 N 话 第 M 页）」，章节列表直接可点。
- `kind == novel`：同上，显示「第 N 章 · 已读 x%」。
- `kind == video`：保持现状，零改动。

### 5.4 书架 `lib/ui/follow/follow_page.dart` 扩展

- 顶部加「收藏 / 书架 / 追剧」分段，来源是各模块的 `libraryKinds` 并集 + 本地关注。
- `style: cover` 用竖版卡片（复用 `drama_grid.dart`），`style: avatar` 用圆形卡（演员/女优）。
- 远端分类只读展示「同步自站点」；写入按 `libraryWrite` 可用性决定是否显示「加入收藏」。
- 本地追更：沿用 `follow_updater` 的「有新章节」角标逻辑。

### 5.5 设置项（`lib/ui/settings/` 新增「阅读」分组）

分页模式 / 阅读方向 / 双页 / 图片质量（原图、压缩）/ 预取页数 / 缓存上限 / 字号 / 行距 / 背景 / 隐藏成人内容。

---

## 6. 缓存与离线

| 内容 | 位置 | 上限 | 失效 |
|---|---|---|---|
| 页图 | `<cache>/comic/<source>/<workId>/<chapterId>/<index>.img` | 256MB / 2000 张（与封面缓存同策略，LRU） | 按时间 LRU |
| 章节文本 | 模块 `host.cacheGet/cacheSet`（`module_host.go:35-36, 376-419`，单值 1MB / 512 项） | 模块自带 | 随模块卸载 |
| 离线包 | `<downloads>/comic/<source>/<workId>/<chapterId>/`（页图 + `meta.json`）；`<downloads>/novel/.../<chapterId>.json` | 用户可见、可删 | 手动 |

- 下载队列复用现有下载页的交互（`lib/ui/downloads/downloads_page.dart`），但存储根独立，避免与视频下载混。
- 并发：每源同时 1 个章节任务，全局 2；失败退避 5s/15s/60s。

---

## 7. 分阶段

| 阶段 | 内容 | 验收 |
|---|---|---|
| **P0 骨架** | 白名单 + 3 接口 + 6 action + 极简漫画/小说页（纯文本版即可） | 20 个免登录源：搜到 → 详情 → 读到第 2 章 |
| **P1 漫画** | 分页/条漫双模式、预取、错误占位、进度、缓存 | manhuagui / baozimh / mangadex / mangabz / zaimanhua 全部可读，切章不卡 |
| **P2 小说** | 分页算法、字号/行距/背景、章节导航、进度锚点 | xs99 / fanqie / xbook / 69shuba 可读，改字号不丢位置 |
| **P3 书架+离线** | `libraryKinds` 分段页、追更角标、按章下载 | jmcomic（需登录）收藏可同步；断网可读已下载章 |
| **P4 登录桥** | `host.settings`、`auth`/`browserFetch` 的 POST 桥 | 解锁剩余 11 个源里至少 ehentai / emby / 69shuba |

---

## 8. 风险与合规

| 风险 | 处理 |
|---|---|
| 成人内容（17/31 为 `adult:true`） | 默认不显示；首次启用需二次确认；设置里可全局关闭；沿用现有用户权限体系 |
| 侵权 | 只做能力、不做内容：不内置源、不转存、不代理分发成品；legado 因侵权公告清空仓库、Kotatsu 因外部压力停更，都是前置教训 |
| 站点风控 | 宿主统一限速与退避；不做验证码绕过、不破解 DRM、不绕付费墙 |
| SSRF | 图片与文本都走 `allowedAddress`（模块 `hosts` 白名单） |
| 内存 | 图片解码前按屏宽采样（`ResizeImage`），长条漫按帧切分 |
| 老版本兼容 | 新能力不提升 api 版本；老 App 因未知能力拒绝加载 = 安全降级 |

---

## 9. 验收清单

- [ ] 无 `comic`/`novel` 的模块：详情页、搜索、追剧行为完全不变（零回归）。
- [ ] 未知能力（如 `foo`）仍然整模块拒绝，并新增一条 loader 单测。
- [ ] `comic` 与 `novel` 同时为 true 的 manifest 被拒绝。
- [ ] `libraryKinds` 缺 `library` 能力 / `id` 非法 / `style` 非法 被拒绝。
- [ ] `comicImage` 命中非白名单域名被拒。
- [ ] 单页 > 20MB 被拒且提示清晰。
- [ ] 页图缓存触达上限后按 LRU 淘汰，不涨内存。
- [ ] 小说改字号后进度不漂移（同一 `offset` 定位）。
- [ ] 进度按用户隔离（切换用户互不影响）。
- [ ] 电视端：左右翻页、返回不退出应用。
- [ ] 断网：已下载章可读，未下载章给出明确提示。

---

## 10. 未决问题

1. 自家模块（`zhibo`/`hongguo` 之外）要不要引入 `api: 4` 显式标注「需要阅读能力」？目前倾向不加，靠能力名自描述。
2. 是否支持 CBZ 导入/导出（Kotatsu 有，Mihon 有）？先不做，P3 之后再评估。
3. 是否需要 OPDS 出口（Kavita/Komga 的做法），让第三方阅读器接我们的书架？暂不做。
4. `libraryWrite` 的 POST 桥是否值得做（Cloudflare 站点必须浏览器上下文）？取决于 P4 的投入产出。

---

## 11. 落地差异记录

（实现后在此记录与本文的偏离。）

## 12. 实施状态（2026-12-15）

本轮已落地 P0–P4 的主体：

- 原生核心：`provider_comic.go`、`provider_novel.go`、`provider_library.go`、`app_reading.go`；模块清单新增 `comic` / `novel` / `libraryKinds` / `settings` / `auth` / `browserFetch` 与配套校验；`sourceList` 下发三个能力位、`libraryKinds`、设置默认值、`loginUrl` / `loginSaveMode` / `browserFetch`。
- 应用动作：`comicPages`、`comicImage`、`novelText`、`libraryKinds`、`libraryItems`、`libraryWrite`、`moduleSettings`、`saveModuleSettings`；漫画/小说源在 `resolve` 时明确拒绝播放。
- 登录桥：复用既有的 `webVerifyCookieHeader` 登录 Cookie 存储，模块 `fetch` 自动带上 Cookie/UA；模块页新增「站源登录与参数」，可打开声明 `auth.url` 的站源登录页，并编辑 `manifest.settings` 参数（类型按默认值校验，未知键忽略）。
- Flutter：`SourceSite` 三个能力位与 `settings` / `loginUrl` 等；`Drama.kind`；`AppRepository` 新增八个方法；漫画阅读器（条漫/分页、缩放、进度、跳章、整话缓存与移除）、小说阅读器（字号、行高、滚动进度、跳章）、书架页（收藏夹切换、分页、读到第几话与缓存数角标）与顶栏入口；详情页按内容类型分流阅读器。
- 缓存与离线：页图 `<cache>/comic-images/...` LRU 256MB / 2000 张；整话离线记录 `reading.offline.v1`，断网时回退到已缓存话的页列表（图片命中本地即不再请求网络）；下载走 `ReadingDownloads` 单并发队列（跨话排队、失败退避重试 3 次），小说自动预取下一章（并发去重）、可缓存/移除整章；书架页顶栏「本地缓存」显示漫画话数与小说章数，可一键清空。

仍未实施：

- CBZ 导入导出与存储用量统计。
- 小说 TTS；书架多选批量操作。
- `libraryWrite` 的浏览器上下文写入：jmcomic 等需要真实登录态的写入仍可能被服务端拒绝，需实机确认。

验证建议：

1. `cd native && go test ./core/ -count=1`（本轮已通过）。
2. `flutter analyze`（2026-12-14 通过：No issues found）；`flutter test` 未执行。
3. 实机：模块页右上角钥匙进入「站源登录与参数」，登录 jmcomic / ehentai 后进书架打开收藏；漫画阅读器点下载图标缓存整话后断网打开应能继续读，连续点两话应看到排队；小说阅读器改字号后进度不丢，打开一章后下一章应自动缓存。
4. 已知限制：图片若来自模块 `hosts` 之外的 CDN 会被拒绝；书架缩略图未启用 `libraryKinds.style`。

## P5 后续：飘天文学站点迁移（2026-12-14）

原模块 ptwxz v1.0.421 的旧站 www.piaotia.com / www.ptwxz.com 已对全站返回 Cloudflare 1020（IP/ASN 级封锁，真实浏览器同样被拒），只能迁移到新站 www.ptwxz.net（镜像 m./sg./tw./hk.）。

新模块 ptwxz 2.0.0（id 不变，安装后覆盖旧版）要点：

- 分类：最新更新 /piaotianallbook_<p>.html、全本 /piaotianfull_<p>.html、九大分类 /piaotiansort_<cat>_<p>.html；榜单 /piaotiantop_<sort>_<p>.html 六种。
- 书籍页 /<id>/：标题取 .title h1，作者/进程/类别取 .xsxq_*，简介取 meta description 中「飘天文学!」后的文本，封面 /files/article/image/<floor(id/1000)>/<id>/<id>s.jpg。
- 目录页：先有倒序「最新12章节」，需从 <dt>…全文顺序章节</dt> 之后再取 <dd> 链接，否则会把最新章节排到开头。
- 正文页：#aaa .p_nr 下的 <p>，过滤浏览器转码提示与站点导航；「下一章」在末章指向目录页，需按是否带 /<id>/<cid>.html 判断。
- 风控：默认域名被挑战时按 www→m→sg→tw→hk 最多尝试 3 个镜像，仍失败则抛「要求人机验证」，由 App 的站源人机验证承接。

安装包：dist/modules/ptwxz.zip（manifest.json + main.js 在根目录）。

## P6 模块巡检（2026-12-14）

巡检方式：
ative/core/module_audit_test.go（设置 MODULE_AUDIT_DIR 指向解包目录，MODULE_AUDIT_ONLY 限定模块）逐个模块跑「分类 → 目录 → 详情 → 正文/图片」，本机出口访问不了的站点另用 curl 复核域名。

30 个阅读模块结论：

- 全链路可用 13 个：alicesw、baozimh、cosplaytele、danbooru、fanqie、gravurelab、jmcomic、mangadex、nhentai、nudecosplay、wnacg、xs99、zaimanhua。
- 已修复：komikindo（主域名迁到 komikindo.blog，manifest hosts 缺新域名导致 303 后被拒）、ptwxz（旧站全站 Cloudflare 1020，见 P5）、manhuaren（作品下架时返回 0 章，改为抛出「已下架或屏蔽」）。
- 需人机验证：pixibb（sexy.pixibb.com 403）、wenku8；在 App 里走「站源人机验证」。
- 站点不可用：69shuba（403 page not found）、guipian 与 sorani（main.js 非法 UTF-8，模块自身损坏）。
- 本机出口不可达、需换网络复核：e-hentai、gelbooru、manga18fx、mangabz、manhuagui、mycomic、pornpics、xbook、mangacopy。

补丁安装包：dist/modules/komikindo.zip、dist/modules/manhuaren.zip（与 ptwxz.zip 一样，manifest.json 与 main.js 位于根目录，可直接在模块管理里安装覆盖）。
