<div align="center">

<img src="Sources/ClashBar/Resources/Assets.xcassets/BrandLogo.imageset/logo.png" width="300" alt="ClashBar Logo" />

# ClashBar

基于 `SwiftUI + AppKit` 构建、由 `mihomo` 驱动的原生 macOS 菜单栏代理客户端，专注轻量、稳定与可观测。

<p>
  <img alt="Platform" src="https://img.shields.io/badge/macOS-13%2B-111111?style=flat-square&logo=apple" />
  <img alt="Swift" src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift" />
  <img alt="Build" src="https://img.shields.io/badge/Build-SwiftPM-0A84FF?style=flat-square" />
  <img alt="i18n" src="https://img.shields.io/badge/i18n-zh--Hans%20%7C%20en-34C759?style=flat-square" />
  <a href="https://github.com/Sitoi/ClashBar/releases" target="_blank" rel="noopener noreferrer">
    <img alt="Version" src="https://img.shields.io/github/v/release/Sitoi/ClashBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/Sitoi/ClashBar/stargazers" target="_blank" rel="noopener noreferrer">
    <img alt="Stars" src="https://img.shields.io/github/stars/Sitoi/ClashBar?style=flat-square&logo=github" />
  </a>
  <a href="https://github.com/Sitoi/ClashBar/issues" target="_blank" rel="noopener noreferrer">
    <img alt="Issues" src="https://img.shields.io/github/issues/Sitoi/ClashBar?style=flat-square&logo=github" />
  </a>
  <a href="https://t.me/clashbars" target="_blank" rel="noopener noreferrer">
    <img alt="Telegram" src="https://img.shields.io/badge/Telegram-@clashbars-26A5E4?style=flat-square&logo=telegram&logoColor=white" />
  </a>
</p>

<p>
  <strong>加入 Telegram 群获取更新与支持：</strong>
  <a href="https://t.me/clashbars" target="_blank" rel="noopener noreferrer">@clashbars</a>
</p>

</div>

<p>
  <img src="./imgs/clashbar-black.png" width="49%" alt="ClashBar Black" />
  <img src="./imgs/clashbar-light.png" width="49%" alt="ClashBar Light" />
</p>

---

## 👋 项目简介

ClashBar 是一款基于 `mihomo` 内核的原生 macOS 菜单栏代理客户端，专注于轻量、稳定、可观测的代理管理体验。  
在不打开复杂主窗口的前提下，你可以在菜单栏中完成配置管理、节点切换、规则刷新、连接排障与系统代理控制。 ✨

## 🤖 项目说明

ClashBar 是一个「纯 AI vibe coding」驱动的自用项目。  
项目在需求整理、实现迭代、文档维护等环节持续与 Codex 协作，以更快验证想法并沉淀可复用实践。 🚀

## 🧱 架构说明

- 架构文档：[`ARCHITECTURE.md`](./ARCHITECTURE.md)

## 🎯 项目初心

ClashBar 的设计目标始终围绕两个关键词：**轻量** 与 **稳定**。

- 🪶 轻量化优先：在打包 `mihomo` Core 的前提下，应用体积目标控制在 **20 MB 以内**。
- 📦 可裁剪交付：移除 Core 后，应用体积目标控制在 **10 MB 以内**，便于快速分发与集成。
- 🛡️ 稳定性优先：优先保证日常可用性与长期运行稳定，避免为短期功能堆叠牺牲可靠性。

## 📏 App 体积对比（macOS）

![APP Size](./imgs/appsize.png)

| 客户端                 | 应用体积 | 相对 ClashBar |
| ---------------------- | -------: | ------------: |
| ClashBar.app (No Core) |   7.6 MB |          1.0x |
| ClashBar.app           |  18.4 MB |          2.6x |
| ClashMac.app           |  75.2 MB |         10.9x |
| Clash Verge.app        | 128.4 MB |         18.6x |
| Clash Party.app        | 496.7 MB |         72.0x |

> [!NOTE]
> 对比数据来自同一台 macOS 环境下 Finder 显示值（截图基准）。不同版本与构建方式会影响最终体积，以上用于说明轻量化设计方向。

## ✨ 核心能力

| 领域             | 能力说明                                   | 业务价值                         |
| ---------------- | ------------------------------------------ | -------------------------------- |
| 🟢 Core 生命周期 | `Start` / `Stop` / `Restart`、高内存守护   | 快速恢复网络可用性，降低中断时间 |
| 🧩 配置管理      | 本地导入、远程导入、批量更新、重载配置     | 多订阅场景下保持配置一致性       |
| 🚦 流量策略      | `Rule` / `Global` / `Direct` 模式切换      | 针对不同网络场景快速切换策略     |
| 🌍 节点运维      | Proxy Group 切换、延迟测试、Provider 更新  | 提升线路质量与稳定性             |
| 📊 可观测性      | 实时速率、连接数、内存、活动连接、内存日志 | 快速定位“慢、断、不通”等问题     |
| 🧯 流量熔断      | 后台识别 TUN 异常放大并定向关闭单连接      | 抑制连接风暴，不改用户网络配置   |
| 🔐 系统集成      | 系统代理开关、开机启动、权限协同           | 与 macOS 深度协作，降低操作成本  |
| 🌐 国际化        | 简体中文 / English                         | 支持团队协作与跨语言使用         |

## ⚠️ 安装与使用前注意事项

先说人话。这些不是“可选建议”，很多时候是能不能正常用的前提：

- 同一时间只保留一个 `mihomo` / Clash 系客户端接管系统代理。请先退出其他同类软件，例如 ClashX、Clash Verge、Clash Nyanpasu、Clash Party、FlClash 等，避免端口、系统代理或 Helper 状态互相覆盖。
- 系统代理功能依赖打包后的应用与 macOS 后台项目授权。请优先使用 Release 页面提供的 `.app` / `.dmg`，并将 `ClashBar.app` 放到 `/Applications` 后再打开。
- 第一次启用系统代理或开机启动时，如果 macOS 弹出后台项目/登录项相关提示，需要去 **系统设置 → 通用 → 登录项** 里允许 `ClashBar`。
- 如果你刚升级、替换了 App，或者系统代理开关点了没反应，最常见的问题不是代码坏了，是 macOS 的后台项目状态卡住了。先去 **系统设置 → 通用 → 登录项**，把 `ClashBar` 后台项目关闭再打开一次，然后回到应用里重试。
- 切换配置、替换 `mihomo` 内核、远程订阅批量更新后，如果行为异常，先执行一次 `Restart`。别急着怀疑规则，先把运行态清干净。

## 🚀 快速上手（用户）

1. 点击菜单栏图标打开 ClashBar 面板。 🖱️
2. 在 `Proxy` 页面选择配置，或导入本地/远程配置。 📥
3. 点击 `Start` 启动 Core；如果刚改过配置或内核，直接用 `Restart` 更稳。 ▶️
4. 选择代理模式：`Rule` / `Global` / `Direct`。 🎛️
5. 在 Proxy Group 中切换节点并执行延迟测试，先确认节点真的通。 📶
6. 验证连通性后再开启系统代理；如果开关未生效，先检查登录项里的 `ClashBar` 后台项目。 ✅

## 🗺️ 功能导航

- 🧭 `Proxy`：实时速率、连接数、内存与守护状态、配置入口、系统代理开关
- 📚 `Rules`：规则统计、规则刷新、Provider 更新
- 🌐 `Connections`：连接过滤、关闭单连接、关闭全部连接
- 🪵 `Logs`：日志级别过滤、关键词检索、日志复制
- ⚙️ `System`：语言、状态栏样式、核心内存控制、`allow-lan` / `ipv6` / `log-level`、端口设置

## 🎯 典型场景

- 🏠 日常办公：根据网络环境快速切换配置与节点，保障在线稳定性。
- 🧪 故障排查：结合 `Connections + Logs` 分析连接异常与规则命中问题。
- 🔁 订阅维护：批量更新远程配置后，一键重载并复核节点延迟。
- 🛡️ 安全优先：敏感信息写入 Keychain，日志内容自动脱敏。

## 📁 数据目录

运行时根目录：

- `~/Library/Application Support/clashbar`

目录结构与职责：

| 路径      | 作用                                               | 管理建议                         |
| --------- | -------------------------------------------------- | -------------------------------- |
| `config/` | 存放用户配置文件（`.yaml` / `.yml`）与订阅导入结果 | 建议纳入备份；可手动维护文件命名 |
| `logs/`   | 历史版本日志目录；当前版本不再写入本地日志文件     | 如有旧日志文件，可按需手动清理   |
| `state/`  | 应用运行状态与会话相关数据                         | 建议由程序维护，不建议手动编辑   |
| `core/`   | 运行时 Core 二进制（如 `mihomo`）                  | 升级/替换前先停止 Core           |

配置发现规则：

- 仅识别 `.yaml` / `.yml` 文件
- 按文件名排序加载
- 未手动指定时，默认选中首个配置

> [!TIP]
> 建议只对 `config/` 做日常维护，其余目录优先交由 ClashBar 管理，以降低运行状态不一致风险。

## 🛡️ Core 内存守护

ClashBar 提供一个本地自愈型的 **核心内存控制** 设置，用于降低 `mihomo` 长时间运行后内存异常增长带来的影响。

可选档位：

- `关闭`（默认）
- `500MB`
- `1GB`
- `2GB`
- `5GB`

行为说明：

- 该设置只对本地 core 生效，不对远端控制目标生效。
- 开启后，ClashBar 会在本地 core 运行期间保持 `/memory` 数据流，以便后台也能检测内存。
- 当 `mihomo` 当前内存达到所选阈值时，ClashBar 会写入一条内存日志，并复用现有 `Restart Core` 流程自动重启。
- 自动重启触发后有固定 10 分钟冷却时间，避免异常配置或短时间峰值导致连续重启。
- Proxy 页面左下角仍显示实时内存值；开启守护时会用有色盾牌图标提示当前处于受保护状态。

> [!NOTE]
> 内存守护是 ClashBar 本地保护策略，不会修改 `mihomo` 配置，也不会同步到远程机器。

## 节点测速、配置诊断与内核维护

- 在代理组弹窗中点击节点右侧的测速按钮可单独测延迟。内核报告节点不可达或超时时，延迟数字会更新为「测速失败」。点击节点名称仍会切换节点。整组或全部组测速完成后会重新读取内核当前选择的节点。
- ClashBar 处于前台时，按 `⌃⌘1`、`⌃⌘2`、`⌃⌘3` 分别切换到规则、全局、直连模式。这些快捷键与面板上的模式按钮作用于同一个本地或远端目标。
- 配置校验失败时可在弹窗中滚动查看详情，点击「复制详情」会复制本次 `mihomo -t` 捕获的错误。ClashBar 监听配置目录和选中文件的变更，包括编辑器以新文件替换旧文件的保存方式。
- 连接页记住协议筛选和排序。重新打开应用后，搜索框从空白开始。
- 在「系统 → 维护」点击「更新 Geo 数据」，由当前选中的本地或远端 core 更新它使用的数据库。具体数据源由该 core 的配置决定。
- 在「系统 → 内核设置 → TUN 协议栈」选择 `system`、`gvisor` 或 `mixed`。确认运行的是 mihomo v1.19.31 或更新的正式版本时，也可选 `mips`。选栈会保留当前 TUN 开关状态。启用 TUN 时切栈可能短暂中断经过 TUN 的连接。
- 本地选栈经内核回读确认后，重启或重载订阅会恢复该偏好，包括 TUN 暂时关闭时。未手动选栈时优先沿用配置；能确认配置省略栈时补 `mixed`，YAML 别名、合并等复杂写法交由内核解析。远端选择只作用于当前远端内核。
- 启动后逐项更新 Provider，避免整份重载打断运行中的 TUN、代理模式和已有连接。进程日志在内存中合并重复行，日志页最多保留 200 条，关闭面板后保留 20 条。

## 🧯 TUN 异常流量自动熔断

本地 core 运行且运行时 TUN 已启用时，ClashBar 会在后台自动检测“进入 TUN 的包量远高于实际外发流量”的异常放大现象；菜单面板关闭时仍然生效。该保护只依赖兼容的 `mihomo` Controller API，不要求修改用户 YAML，也不限制用户替换 custom core。

触发过程：

1. 空闲状态下约每 10 秒开启一个 1 秒采样窗口；TUN 超过 `10,000 PPS` 后锁定异常方向。
2. 锁定方向必须连续 3 个约 1 秒样本同时满足：
   - TUN 仍超过 `10,000 PPS`；
   - TUN PPS 至少达到其他接口同方向 PPS 的 8 倍，并额外高出 5,000 PPS；
   - core 同方向有效载荷至少为 `64 KiB/s`；
   - TUN 字节速率至少为 core 有效载荷速率的 1.5 倍。
3. 触发后读取完整 `/connections` 快照，在连续两个归因窗口中寻找同一个稳定候选。候选必须是 TUN 连接、方向增量至少 `64 KiB`、唯一第一名且占同方向 TUN 增量至少 80%，同时保持相同的 tracker UUID、启动时间和绝对进程路径。
4. ClashBar、`mihomo` 以及完整路径中含 `clash` / `mihomo` 的进程会被保护；连接快照不完整、候选不唯一或身份发生变化时不执行恢复动作。
5. 归因成功后只调用 `DELETE /connections/<tracker-uuid>` 关闭该精确连接，不执行关闭全部连接。关闭后还会确认 UUID 已消失、同方向 TUN PPS 已降至关闭前的 20% 以下，并且异常守恒条件已经解除。

恢复限速采用**滚动 30 秒窗口**：

- 任意滚动 30 秒内最多发起 3 次精确连接关闭；这不是应用整个运行期间的总次数上限。
- 旧尝试超过 30 秒后会自动移出窗口并恢复额度，因此反复重连的异常程序仍会继续被检测和定向处理。
- 只有已经完成归因、即将发送精确 DELETE 的动作才占用额度；普通采样失败或无法确定唯一候选不计次数。
- 达到窗口上限后暂不执行第 4 次 DELETE，并进入短暂冷却；不会为了继续处理而扩大到其他应用或全局网络状态。

安全边界：

- 不关闭或切换 TUN；
- 不重启或替换 core；
- 不关闭全部连接；
- 不修改 YAML、运行时配置或用户规则；
- 不自动添加 `BLOCK` / `DIRECT` 规则；
- 不创建新的本地数据或日志文件，诊断信息只保留在当前会话内存中；
- 仅对本地 core 生效，不对远端控制目标执行自动连接关闭。

> [!IMPORTANT]
> 该机制优先避免误伤其他应用：如果无法在两个连续归因窗口中证明某一个连接稳定且占绝对主导，ClashBar 会保持现状，不会猜测性关闭连接。

## 🪵 日志策略

当前版本取消了 ClashBar 本地日志文件写入：

- 不再创建或追加 `~/Library/Application Support/clashbar/logs/clashbar.log`
- 不再创建或追加 `~/Library/Application Support/clashbar/logs/mihomo.log`
- `Clear Logs` 只清空内存日志，不会创建、清空或截断磁盘文件
- 既有 `logs/` 目录和历史日志文件可能仍然存在，但当前版本不会继续写入

仍然保留的能力：

- ClashBar 自身日志继续进入内存日志列表
- `mihomo` stdout/stderr 继续进入内存日志列表
- 打开 Logs 页面时，仍可查看当前会话内最近日志
- 其他外部面板（例如 zashboard）仍可直接连接 `mihomo` 的 `/logs` 能力，不依赖 ClashBar 本地文件

> [!IMPORTANT]
> 日志现在只保存在当前会话内存中。应用退出后，ClashBar 不再保留本地日志文件；如果需要长期留存，请使用外部采集方式。

## 🔄 内核目录与切换

运行时内核路径：

- `~/Library/Application Support/clashbar/core/mihomo`

首次启动会将应用内置内核复制到上述目录。后续运行统一使用该路径，避免改写已签名的 app bundle。

切换内核步骤：

1. 在 ClashBar 中执行 `Stop`，确保当前内核进程已停止。
2. 准备目标内核可执行文件（如 `mihomo`，命名需要保存一致）。
3. 返回 ClashBar，执行 `Start` 或 `Restart`。

异常处理：

- 若切换后出现缓存兼容问题，可清理缓存后重试：

```bash
rm -f "$HOME/Library/Application Support/clashbar/cache.db"
```

- 使用 TUN 模式时，切换内核后可能需要重新授权相关权限（root + setuid）。

## ❓ 常见问题

### 1) macOS 提示“已损坏”或“无法验证开发者” 🔒

**现象**：应用首次启动被系统拦截。  
**原因**：macOS Gatekeeper 对未公证应用的默认安全策略。

**处理步骤**

1. 将应用放置到 `/Applications/ClashBar.app`。
2. 打开 **系统设置 → 隐私与安全性**，点击「仍要打开（Open Anyway）」。
3. 若仍被拦截，可移除隔离标记后重试：

```bash
sudo xattr -r -d com.apple.quarantine /Applications/ClashBar.app
```

### 2) 系统代理开启失败 ⚙️

**现象**：点击系统代理开关后未生效或立即回退。  
**原因**：通常与权限授权、Helper 状态、应用安装位置，或 macOS 后台项目状态卡住有关。

**处理步骤**

1. 确认使用的是打包后的应用，并位于 `/Applications`。
2. 在 **系统设置 → 通用 → 登录项** 中允许 `ClashBar` 后台项目；如果已经允许但仍异常，先手动关闭再重新打开一次。
3. 确认没有其他 `mihomo` / Clash 系客户端正在接管系统代理。
4. 回到应用执行一次 `Restart` Core 后再次开启系统代理。
5. 如仍失败，打开 `Logs` 检查关键错误并提交 Issue。

### 3) 切换节点后网络无变化 🌐

**现象**：已切换 Proxy Group 或节点，但访问效果未变化。  
**原因**：常见于模式不匹配、节点未生效或配置未重载。

**处理步骤**

1. 执行一次延迟测试，确认目标节点可用。
2. 确认当前模式为 `Rule` 或 `Global`（避免误处于 `Direct`）。
3. 重新选择目标 Proxy Group/节点，并执行 `Restart` Core。

### 4) 远程配置更新后未生效 🔁

**现象**：远程更新成功，但节点或规则未刷新。  
**原因**：配置列表未重载或当前生效配置未切换到最新版本。

**处理步骤**

1. 先执行远程更新，再点击 `重载配置`。
2. 重新选择目标配置，确认当前生效项已切换。
3. 如仍异常，检查 `Logs` 中是否存在拉取失败或解析错误。

### 5) 请求没有按预期走代理 🧭

**现象**：部分域名/IP 走向与预期策略不一致。  
**原因**：通常是规则命中顺序、分流策略、配置内容，或者系统当前实际生效的代理并不是 ClashBar 导致。

**处理步骤**

1. 先退出其他 `mihomo` / Clash 系客户端，排除系统代理被别的软件覆盖。
2. 在 `Rules` 页面检查命中规则与策略结果。
3. 在 `Connections` 定位对应连接，核对目标地址与链路。
4. 在 `Logs` 通过关键词过滤交叉验证最终路由决策。

### 6) 为什么 `logs/` 目录还在，但日志文件不再增长？ 🪵

**现象**：`~/Library/Application Support/clashbar/logs/` 目录仍存在，但 `clashbar.log` / `mihomo.log` 不再更新。  
**原因**：当前版本保留统一工作目录结构，但已经切断本地日志文件写入路径。

**说明**

1. 目录存在不代表当前版本会写入日志文件。
2. 如果里面还有旧的 `clashbar.log` / `mihomo.log`，它们是历史遗留文件，可按需删除。
3. 当前日志只在应用运行期间保存在内存里，用于 UI 展示和当次排障。

## 🙌 反馈与支持

- Telegram 社区：<https://t.me/clashbars>
- Issue / PR：欢迎提交功能建议、稳定性问题与文档修正。 💬

## 👥 贡献者

感谢所有参与贡献的开发者：

[![Contributors](https://contrib.rocks/image?repo=Sitoi/ClashBar)](https://github.com/Sitoi/ClashBar/graphs/contributors)

## 🙏 致谢

- 感谢 [OpenAI Codex](https://openai.com/codex/) 在需求拆解、工程实现与文档优化中的持续协作。 🤝
- 感谢 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) 提供稳定可靠的 Core 能力。

## ✨ Star 数

[![Star History Chart](https://api.star-history.com/svg?repos=Sitoi/ClashBar&type=date&legend=top-left)](https://www.star-history.com/#Sitoi/ClashBar&type=date&legend=top-left)

## 📄 许可证

本项目采用 `GPL-3.0 license`，详见 [LICENSE](LICENSE)。
