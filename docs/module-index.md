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

同一模块可以按 `api` 保留多个条目，应用选择自己能用的最高 `api`。`sha256` 不符、`api` 超出范围或条目字段不合法时，应用跳过该条目。

## 分类

条目可带 `category`，应用按它把模块分到模块页的分类里：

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

模块的 `manifest.json` 也可以声明 `category`，索引条目里的值优先。两者都没有时，应用按模块名称与描述推断，推断不出时限制级模块归入影视，其余归入其他。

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
  "repo": "guoapp-modules/pack",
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

## 生成

索引仓库的 `scripts/update_index.py` 按 `modules.json` 里列出的仓库拉取最新 Release：根目录有 `manifest.json` 时按单模块处理，否则扫描第一层子目录，逐个校验并写成带 `path` 的条目。
