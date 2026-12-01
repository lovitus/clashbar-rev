# ClashBar Architecture

## 概览

ClashBar 采用 `SwiftUI + AppKit + SwiftPM`，整体架构是：

- `Feature-first MVVM`
- `Clean Architecture`
- `Session-centered application orchestration`

目标不是做一套教科书式的“纯”分层，而是在 macOS 菜单栏应用、`mihomo` Core 控制、系统代理 Helper、运行时流式数据这几个现实约束下，形成一套**长期可维护、边界清晰、可渐进演进**的工程结构。

当前仓库的核心原则是：

1. `Features` 负责 UI、ViewModel 和页面局部状态。
2. `Domain` 定义模型、仓储协议和用例，不依赖具体实现。
3. `Infrastructure` 提供 API、进程、文件系统、系统能力等具体实现。
4. `App/Session` 负责全局会话状态与跨模块协调，但尽量不直接承载底层实现细节。
5. `ProxyHelper` 与主 App 严格分 Target，`ProxyHelperShared` 仅承载跨进程共享协议。

---

## 目录结构

当前主要目录如下：

```text
Sources/
├── ClashBar
│   ├── App
│   │   ├── ClashBarApp.swift
│   │   ├── Composition
│   │   └── Session
│   ├── Domain
│   │   ├── Entities
│   │   ├── Repositories
│   │   └── UseCases
│   ├── Features
│   │   ├── MenuBar
│   │   └── StatusBar
│   ├── Infrastructure
│   │   ├── API
│   │   ├── Config
│   │   ├── Persistence
│   │   ├── Process
│   │   └── System
│   ├── Resources
│   └── Shared
├── ProxyHelper
│   ├── Daemon
│   └── LaunchDaemons
└── ProxyHelperShared
```

### App

`App` 只处理应用入口、对象装配和会话层。

- `ClashBarApp.swift`
  App 入口、CommandMenu、AppDelegate 挂接。
- `Composition`
  负责依赖装配。
  例如 `DependencyContainer.swift`、`AppCommandsViewModel.swift`
- `Session`
  负责全局状态与跨功能编排。
  - `AppSession.swift`
  - `AppSessionTypes.swift`
  - `Coordinators`
  - `Extensions`
  - `Stores`

### Domain

`Domain` 是业务语义中心。

- `Entities`
  领域模型与运行时数据结构。
- `Repositories`
  仓储协议定义。
- `UseCases`
  应用级动作与查询逻辑。

### Features

`Features` 是表现层。

- `MenuBar`
  菜单栏弹层各个页面。
- `StatusBar`
  顶部状态栏图标、Popover、布局模型。

### Infrastructure

`Infrastructure` 是脏活累活的实现层。

- `API/Client`
  低层 API client
- `API/Repositories`
  仓储协议的默认实现
- `Config`
  配置目录和导入逻辑
- `Persistence`
  剪贴板等持久化和系统 I/O；当前运行日志不再落盘
- `Process`
  `mihomo` 进程控制
- `System`
  系统代理、TUN、登录项、Reachability、Release 检查

### ProxyHelper / ProxyHelperShared

- `ProxyHelper`
  独立守护进程 Target，负责修改系统网络代理。
- `ProxyHelperShared`
  跨进程共享协议和模型。

这两个 Target 必须与主 App 保持边界清晰，不能混放在 `ClashBar` 内部。

---

## 分层职责

### 1. App / Session 层

`AppSession` 是当前应用的全局会话中心，但它不是 Repository，也不是 API Client。

它负责：

- 暴露全局 `@Published` 状态
- 协调跨模块流程
- 管理页面间共享运行态
- 把 View 层动作转发给 UseCase / Repository
- 管理 ClashBar 本地策略，例如核心内存控制、后台数据采集覆盖和内存日志缓冲

它不应该负责：

- 直接构造网络请求
- 直接访问文件系统细节
- 直接承载大量纯算法逻辑
- 直接承担具体系统能力实现

当某段代码更像“流程编排”时，优先放到 `App/Session/Coordinators`。  
当某段代码只是“围绕 AppSession 的轻量辅助方法”时，才放到 `App/Session/Extensions`。

#### Core 内存控制

核心内存控制是一个 App 本地保护策略，不属于 `mihomo` runtime config：

- 设置值通过 `@AppStorage("clashbar.core.memory.control.level")` 保存在本地。
- 固定档位由 `CoreMemoryControlLevel` 表示，枚举只承载阈值和本地化 key，不直接生成 UI 文案。
- 判断逻辑位于 Session 层的 memory stream 解码之后，收到 `MemorySnapshot` 后再决定是否触发现有 `restartCore()`。
- 该能力只对本地 core 生效；remote target 下不强制开启内存流，也不触发自动重启。
- 为了避免重启风暴，自动重启触发尝试有固定 10 分钟冷却时间。

这个设计避免把本地自愈策略下沉到 `MihomoProcessManager`，也避免污染 `/configs` 同步链路。

#### 日志策略

当前版本的日志策略是“采集与展示保留，磁盘持久化删除”：

- `mihomo` stdout/stderr 仍由进程管理器采集并回调到 Session。
- ClashBar 自身日志和 `mihomo` 日志都进入内存日志列表。
- Logs 页面仍然基于内存日志展示、过滤、复制。
- 不再创建、追加或清空 `clashbar.log` / `mihomo.log`。
- `logs/` 目录可以继续由工作目录初始化流程创建，但它不再代表运行日志会落盘。

因此，日志采集能力仍属于运行态可观测性；日志文件持久化不再属于当前架构的一部分。

### 2. Domain 层

`Domain` 不感知 SwiftUI，不依赖 AppKit，不依赖具体资源路径，也不依赖 `mihomo` 的实现类。

它负责：

- 定义业务模型
- 定义仓储协议
- 定义动词明确的 UseCase

当前 UseCase 大致分成几类：

- `Core`
- `Config`
- `Proxy`
- `Providers`
- `Maintenance`
- `Session`
- `Presentation`
- `System`

其中：

- `Presentation` 用于把底层数据加工成 View 可消费的状态
- `Session` 用于运行时编排相关纯逻辑
- `System` 用于系统代理、TUN、登录项等能力封装

日志展示的 `Presentation` 用例应基于完整内存日志先过滤，再按 UI 展示上限截断，避免较旧但仍保留在内存中的命中项被提前丢弃。

### 3. Features 层

`Features` 使用 MVVM。

约定如下：

- `View`
  只负责渲染和事件分发
- `ViewModel`
  负责视图状态、用户动作、局部状态整理
- 复杂页面允许有局部 `State` 或二级 ViewModel

当前仍有一部分 View 直接读取 `AppSession`，这是一个有意保留的过渡态。  
后续如果继续演进，优先方向是：让更多 View 改为只依赖 ViewModel 的输出。

### 4. Infrastructure 层

`Infrastructure` 只做实现，不持有业务决策权。

例如：

- `MihomoAPIClient`
  只负责协议层通信
- `DefaultRuntimeConfigRepository`
  只负责把 `RuntimeConfigRepository` 协议映射到 API
- `MihomoProcessManager`
  只负责进程生命周期
- `SystemProxyService`
  只负责系统代理写入/查询

如果某个实现开始出现“是否要这么做”的业务判断，通常说明这段逻辑应该回到 `UseCase` 或 `Coordinator`。

---

## 依赖方向

严格依赖方向如下：

```text
Features -> App/Session -> Domain -> Infrastructure
```

更准确地说：

- `Features` 可以依赖 `AppSession`、ViewModel、Domain 模型
- `AppSession` 可以依赖 UseCase、Repository 协议、Infrastructure 默认实现
- `Domain` 不能依赖 `Features`、`AppKit`、`SwiftUI`
- `Infrastructure` 可以依赖 `Domain`

禁止的方向：

- `Domain -> Features`
- `Domain -> App`
- `Features -> Infrastructure concrete types`
- `ProxyHelperShared -> ClashBar`

---

## 资源策略

当前资源目录是：

```text
Resources/
├── Assets.xcassets
├── Localizable.xcstrings
├── ConfigTemplates
└── bin
```

### 关于现代资源

仓库已经采用：

- `Assets.xcassets`
- `Localizable.xcstrings`

但需要注意：

当前项目仍然是**纯 SwiftPM 可执行 Target**，不是 Xcode App Project。  
因此 SwiftPM 在当前链路下会把这些资源按文件复制，而不是像 Xcode App 工程那样统一编译成标准 Apple 资源产物。

所以当前实现采用的是：

- 目录结构现代化
- 运行时直接读取 `Assets.xcassets` 中的原始图片文件
- 运行时直接解析 `Localizable.xcstrings`

这不是最标准的 Apple 资源运行方式，但它满足：

- 继续保持纯 SwiftPM
- 不引入 `.xcodeproj`
- 目录结构现代化

### 品牌资源

品牌资源由 `BrandIcon` 统一加载。  
它不直接暴露文件系统细节给上层 View。

### 本地化

本地化由 `L10n` 统一访问。  
当前对外接口仍保持：

```swift
L10n.t("some.key", language: .zhHans)
```

这样做的目的是让上层业务与资源迁移解耦。

---

## 运行时主流程

### App 启动

1. `ClashBarApp` 启动
2. 创建 `DependencyContainer`
3. 创建 `AppSession`
4. 创建状态栏控制器 `StatusItemController`
5. 初始化资源、目录、日志和默认配置
6. 根据策略决定是否自动启动 Core、是否恢复运行态

### 菜单栏打开

1. `StatusItemController` 打开 Popover
2. `AppSession` 标记 `isPanelPresented = true`
3. `PollingCoordinator` 根据当前 tab 调整采集策略
4. `StreamsCoordinator` 视需要打开对应 WebSocket 流

### Core 启动

1. `AppSession` 发起启动请求
2. `Core` UseCase 验证配置
3. `CoreRepository` 调用 `MihomoProcessManager`
4. 启动后刷新运行态、补齐 Provider/ProxyGroups/TUN/SystemProxy 等状态

### Provider / 规则刷新

1. Feature 层发起动作
2. `AppSession` 调度 Provider 相关 coordinator
3. UseCase 调用 `ProvidersRepository`
4. Repository 通过 API client 读取或更新
5. 结果回写到 `AppSession` 的共享状态

---

## 代码规范

### 1. 命名

- 类型名优先表达角色，不重复目录语义
  例如 `Provider.swift`，而不是 `ProviderModels.swift`
- `UseCase` 名称优先表达动作或结果
  例如：
  - `StartCoreUseCase`
  - `FetchMediumFrequencySnapshotUseCase`
  - `BuildProxyGroupsPresentationUseCase`
- `Default...Repository` 统一表示基础设施默认实现

### 2. View / ViewModel

- ViewModel 输出应尽可能面向 State，而不是把 `AppSession` 整个暴露给 View
- View 中不要堆叠复杂业务逻辑、排序逻辑、合并逻辑
- 局部 UI 逻辑可以保留在 Feature 内部，不要过早下沉

### 3. AppSession

- `AppSession` 保持为会话状态中心
- 新增逻辑优先问自己：
  - 这是状态？
  - 这是纯逻辑？
  - 这是流程编排？
  - 这是底层实现？

对应归属：

- 状态：`AppSession`
- 纯逻辑：`UseCase`
- 流程编排：`Coordinators`
- 实现：`Infrastructure`

### 4. Repository

- 协议放 `Domain/Repositories`
- 默认实现放 `Infrastructure`
- 不把 `MihomoAPIClient` 暴露给 ViewModel 或 Feature

### 5. 资源与脚本

- `Scripts` 不应依赖过时资源路径
- 资源路径修改时，必须同步更新：
  - `Package.swift`
  - `Scripts`
  - `README`
  - 运行时资源加载代码

---

## 当前仍保留的技术折中

这份架构不是“绝对纯粹”的 Clean Architecture，而是工程化折中。

当前仍保留的现实妥协包括：

- 部分 View 仍直接观察 `AppSession`
- `AppSession` 仍然比较大
- 纯 SwiftPM 下对 `xcassets/xcstrings` 的支持采用运行时原文件读取

这些不是缺陷，而是当前构建方式和 macOS 能力集成下的现实平衡。

---

## 永久排除的上游功能

- 规则搜索、按策略分组及配套的 20,000 条规则内存保留策略。此分支保留现有规则预览上限。
- 通过管理员授权脚本安装系统代理 Helper。此分支沿用 `SMAppService` 的注册与授权流程。
- 上游 PR #123 的应用、域名、节点累计流量统计。这种统计依赖后台持续处理连接明细。

## 回灌验收

在 GitHub-hosted macOS runner 上，使用对应架构的 mihomo `v1.19.34` 和 `v1.19.30` 可重跑真实 controller 验收。fixture 在独立目录中启动两个只监听回环地址的内核，为测速和 Geo 更新提供本机 HTTP 服务。TUN 初始关闭。

```sh
python3 Tests/Fixtures/with_mihomo.py "$MIHOMO_CURRENT" "$MIHOMO_OLDER" swift test
```

每个 fixture 配置均先经过对应内核的 `-t` 校验。订阅验收核对运行模式、重载次数和进程 PID。Geo 验收比对两个目标的数据库内容。菜单验收使用原生 `NSMenu` 分派组合键，并回读当前目标的运行模式。

隔离的 hosted runner 可提供 `CLASHBAR_TEST_ACTIVE_TUN_BINARY`，指定具备创建 TUN 接口权限的独立 `v1.19.34` 测试内核启动器，关闭其标准输入时结束进程。此项验收先开启 TUN，再依次选择 `gvisor` 和 `mips`，每次回读开关和栈。测试配置关闭自动路由和 DNS 劫持。此前仅对旧版内核验证活动 `gvisor` 的 `CLASHBAR_TEST_ACTIVE_TUN=1` 用法仍可独立运行。

`CLASHBAR_TEST_LOCAL_TUN_BINARY` 可在同一隔离 runner 上指定由 ClashBar 直接管理的回环测试内核启动器。fixture 为它生成一次性控制器口令。验收在活动 TUN 下重新加载订阅和更新规则 Provider，再从控制器核对开关、协议栈、模式以及实际更新的规则数。两条测试连接均以 runner 自身为目的地；按 UUID 关闭一条后，另一条应继续存在。换栈前的流量样本会作废，30 秒内已执行的断连次数继续累计。

## 后续演进建议

如果后续继续优化，优先顺序建议是：

1. 给关键 UseCase、ViewModel 补测试
2. 继续减少 Feature 对 `AppSession` 的直接读取
3. 将部分 `AppSession+Extensions` 继续实体化为 coordinator/service
4. 如果未来接受 Xcode Project，则再把资源链路切回更标准的 Apple 编译资源模式
