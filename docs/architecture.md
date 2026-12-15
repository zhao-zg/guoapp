# 架构约定

## 目标结构

| 目录 | 职责 |
| --- | --- |
| `lib/core/bridge/` | FFI、worker isolate 池、请求封装，以及超时、权限、无痕和档案 epoch 策略 |
| `lib/core/contracts/` | 按领域划分的 action 常量、请求/响应模型与 codec |
| `lib/features/<功能>/` | 功能的应用层与界面层，依赖 core、storage、features 和共享 UI |
| `lib/storage/` | 本地文件原子写、写入队列与各数据域仓库 |
| `lib/ui/` | 既有界面目录；新共享组件优先放入 `lib/ui/shared/`，新增逻辑不要写到根目录 |
| `native/core/` | Go 运行时；入口在 `app_runtime.go`，action 注册表在 `action_registry.go`，请求结构在 `native_requests.go`，业务按领域分文件 |

旧的平铺文件保留为兼容出口，随所属功能迁移；公共类不因迁移而改名。

## 依赖方向

- `lib/core` 只依赖 `lib/core`。
- `lib/storage` 只依赖 `lib/core`、`lib/storage` 以及暂未迁移的 `lib/models.dart`、`lib/app_language.dart`。
- `lib/features` 可依赖 `lib/core`、`lib/storage`、`lib/features`、共享 UI 以及尚未迁移的共享模型/翻译文件。
- 核心和存储不得依赖界面或功能层。

这些规则和文件行数预算由 `scripts/check_architecture.py` 检查；存量文件预算记录在
`scripts/architecture_baseline.json`，拆分文件后运行 `--update-baseline` 下调预算。

## 桥接契约

- Dart 侧所有 action 名放在 `BridgeAction`，业务代码不散写 action 字符串。
- `NativeRepository` 的方法签名和 `AppRepository` 的方法集合保持兼容，`FakeRepository` 无需因拆分改动。
- Go 侧 action registry 是唯一分发入口；每个 action 声明超时、read/取消语义和 handler，请求按动作使用类型化结构，响应 JSON 字段与错误结构保持兼容。
- Dart 与 Go 共享 `test/fixtures/bridge/` 下的 golden 夹具；新增或修改 action 必须同步夹具。
- 本地文件与旧版 JSON 保持兼容；本地快照遇到未知键会整体报错，新设置存到快照外的独立键。

## 播放与存储边界

- `PlaybackTimeline` 是播放器流的唯一订阅者，按消费者需要的节流频率分发进度和离散状态；组件的定时器与订阅必须在销毁时全部释放。
- 播放会话由 `PlaybackSession` 门面与加载、预加载、持久化、健康恢复、媒体绑定和弹幕绑定组件组成，时间常量保持原有行为。
- 本地存储写入经过串行队列；关键写入立即落盘，非关键写入可合并，生命周期切换、档案切换和 WebDAV 同步前等待 flush。
- 性能埋点只写会话级汇总，无痕模式不写入，诊断内容不含 URL 和标题。

## 上游与检查

- PR、推送 `main` 和发布流程都会运行 `.github/workflows/checks.yml`；发布任务要求 checks 成功。
- 上游同步工作流只更新 `sync/upstream` 分支并创建 PR，冲突时停止，不再直接推 `main`。
- 目录和文件移动必须同步更新 `docs/feature-inventory.md`；该清单中的路径由架构检查校验。
