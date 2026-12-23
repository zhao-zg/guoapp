# 模块索引

应用内模块商店读取 `index.json`，按条目里的仓库、标签和文件内容下载站源。

## 索引格式

```json
{
  "format": 1,
  "modules": [
    {
      "id": "4kvm",
      "name": "4K影视",
      "version": "1.0.0",
      "description": "…",
      "api": 1,
      "adult": false,
      "category": "video",
      "kind": "video",
      "repo": "zhao-zg/4kvm",
      "tag": "v1.0.0",
      "sha256": {
        "manifest.json": "…",
        "main.js": "…"
      }
    }
  ]
}
```

同一模块可以按 `api` 保留多个条目，应用选择自己能用的最高 `api`。`sha256` 不符、`api` 超出范围或条目结构不合法时，应用跳过该条目。`category` 或 `kind` 缺失、非法时按缺失处理，不影响安装和启动。

## 分类与内容类型

`category` 是显式填写的浏览分类，应用按它把模块分到模块页的分类里：

| 值 | 分类 |
| --- | --- |
| `drama` | 短剧 |
| `video` | 影视 |
| `anime` | 动漫 |
| `comic` | 漫画 |
| `gallery` | 图集 |
| `novel` | 小说 |
| `live` | 直播 |
| `audio` | 音声 |
| `service` | 媒体服务器 |
| `other` | 其他 |

`kind` 是派生字段，不能手工填写，也不在 `manifest.json` 中声明。它由清单里的 `comic`、`novel` 与 `capabilities` 统一推导：

| 条件 | `kind` |
| --- | --- |
| `comic` 与 `novel` 均为 `true`，或同时声明 `comic`、`novel` 能力 | `mixed` |
| 仅 `comic` | `comic` |
| 仅 `novel` | `novel` |
| 其余 | `video` |

分类来源与优先级：

1. 模块商店条目：索引条目的 `category`，安装时写入本地安装记录。
2. 已安装模块：本地安装记录 `module-catalog.json` 中的 `category`，断网或重启后仍与商店一致。
3. 直接安装、侧载与内置模块：清单 `manifest.json` 的 `category`。
4. 没有显式分类时只用 `kind` 兜底：`comic` 归入漫画，`novel` 归入小说，`mixed` 与 `video` 归入其他。

应用不再根据模块名称、描述或模块标识推断分类。清单里的 `category` 非法时按缺失处理。

新模块的 `manifest.json` 应声明 `category`。索引里已登记的旧模块可由索引仓库 `modules.json` 的 `categories` 集中映射；清单与集中映射同时存在时必须一致。两者都缺失或值非法时，索引生成失败。

## 单模块项目

一个仓库一个模块，`manifest.json` 与 `main.js` 放在标签对应的根目录。条目不带 `path`，应用下载：

```
https://raw.githubusercontent.com/<repo>/<tag>/manifest.json
https://raw.githubusercontent.com/<repo>/<tag>/main.js
```

标签须为 `v<manifest 的 version>`，仓库名须与模块标识相同。

## 多模块项目

一个仓库可以发布多个模块，每个模块一个子目录，各自带 `manifest.json` 和 `main.js`：

```
modules/foo/manifest.json
modules/foo/main.js
modules/bar/manifest.json
modules/bar/main.js
```

索引里每个模块各自一条，用 `path` 指向子目录：

```json
{
  "id": "foo",
  "name": "Foo",
  "version": "1.2.0",
  "repo": "zhao-zg/pack",
  "tag": "v2.0.0",
  "path": "modules/foo",
  "sha256": { "manifest.json": "…", "main.js": "…" }
}
```

应用下载时把 `path` 拼在标签后面，其余校验与单模块相同：

```
https://raw.githubusercontent.com/<repo>/<tag>/modules/foo/manifest.json
https://raw.githubusercontent.com/<repo>/<tag>/modules/foo/main.js
```

约定：

- `path` 只能是普通目录名，不能以 `/` 开头，不能包含 `.`、`..`。
- 子目录名就是模块标识，`manifest.json` 的 `id` 须与目录名相同。
- 标签是整个项目的发版标签，条目的 `version` 取各自 `manifest.json` 的版本，不必等于标签。
- 只识别根目录下第一层子目录里的模块，更深的目录不参与索引。

## 兼容性

旧版应用不认识 `path`，会按根目录下载并因校验不符拒绝安装，但不会影响其他条目。多模块项目的条目应在应用 2.0.7+147 起可用后再上架。

`category`、`kind` 是格式 1 的可选追加字段，旧版应用会忽略它们，不需要提升格式版本。

`requirements` 同样是可选追加字段，由 `update_index.py` 从 `manifest.json` 推导，供应用在选择列表里提示「需登录」（清单声明了 `auth.url`）或「需配置」（清单声明了设置项）；缺失或空数组表示没有已知依赖。应用会忽略未知值，旧版应用忽略整个字段。

## 可用性检测

模块列表里的 `requirements` 只说明静态依赖；站点能否真正返回内容只能在安装后探测。应用在模块页后台低并发调用 `moduleProbe`（先看首页目录，没有内容再看分类）把结果缓存在本地设置里，失败只作为提示、不影响选择和启用。

## 生成

索引仓库的 `scripts/update_index.py` 按 `modules.json` 里列出的仓库拉取最新 Release：根目录有 `manifest.json` 时按单模块处理，否则扫描第一层子目录，逐个校验并写成带 `path` 的条目。

`modules.json` 的 `repos` 列出仓库，`categories` 为旧模块提供集中分类映射。生成器为每个条目写入 `category` 与推导出的 `kind`，并在写出 `index.json` 前校验所有条目的字段。

> AI生成
