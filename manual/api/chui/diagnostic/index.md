[chui](../../index.md) › chui.diagnostic

# chui.diagnostic

```cangjie
import chui.diagnostic.*
```

GuardKit 诊断包：调试态事件记录、有界性能会话、脱敏文档，以及两个报告类型——
`GuardKitPlatformDiagnostics`（跨平台收据）与
`CommandRecording`（一帧的绘制命令与回放规则）。

Debug 构建包含 GuardKit；Release 构建默认排除，同名 API 仍可编译但采集路径不产出数据。
两条排除门在构件上验证这一点：`scripts/verify-platform-diagnostics-exclusion.sh` 与
`scripts/verify-privileged-release-exclusion.sh`。

移动端（iOS、iPadOS、HarmonyOS、Android）由宿主显式实现
`MobilePlatformDiagnosticsAdapter`，用 `MobilePlatformDiagnosticsFacts` 回传已经观测到的
有限事实。框架不从构建目标或环境变量猜测移动平台；未注入适配器时收据保持
`unknown / unavailable`，不把缺失值填成成功。

## 类型

**类**

| 类型 | 说明 |
|---|---|
| `CommandRecording` | 一帧的绘制命令及其发出时的身份与几何；回放准入在 `acceptsReplay`。 |

**结构**

| 类型 | 说明 |
|---|---|
| `GuardKitPlatformDiagnostics` | 跨平台统一脱敏收据。 |
| `MobilePlatformDiagnosticsFacts` | 移动宿主提交的有界运行时事实；不含设备标识、截图、输入文本或原生日志。 |
| `GuardKitCounters` | 事件存储的计数与容量。 |
| `PerfSample` | 一次性能采样。 |
| `PerfSnapshot` | 有界性能会话的快照。 |
| `PerfMetricSummary` | 单个指标的分位摘要。 |

**接口**

| 类型 | 说明 |
|---|---|
| `MobilePlatformDiagnosticsAdapter` | 移动宿主的单方法适配器，返回 `Option<MobilePlatformDiagnosticsFacts>`。 |

**枚举**

| 类型 | 说明 |
|---|---|
| `GuardKitKind` | 事件族。 |
| `PlatformFamily` | 操作系统族。 |
| `PlatformAvailability` | `available` / `unavailable`。 |
| `PlatformLifecycleState` | 窗口或 Surface 的生命周期位置。 |
| `PlatformOrientation` | 粗粒度方向。 |
| `ReplayDecision` | `Accepted` 或 `Rejected(理由)`。 |
| `PerfMetric` | 性能指标。 |
| `PerfBuildMode` | debug 或 release。 |

## 函数

| 函数 | 说明 |
|---|---|
| `guardKitEnabled` / `enableGuardKit` / `disableGuardKit` / `clearGuardKit` | 事件存储开关。 |
| `recordGuardKitEvent` | 记一条事件。 |
| `guardKitSnapshotJson` | 事件存储的 JSON 快照。 |
| `collectPlatformDiagnostics(adapter: ...)` | 取一份平台收据；显式移动宿主应传入适配器，release 下即使传入也返回 `unavailable`。 |
| `platformFamilyName` | 族的稳定拼写。 |
| `recordFrameCommands` / `recordCurrentFrame` | 采集一帧命令；release 下返回空录制。 |
| `commandRecordingFieldIsSafe` | 字段是否可持久化（指针与 host-path 拒绝）。 |
| `textFieldToken` | 文本的代币：长度 + 稳定散列，不含原词。 |

## 移动宿主调用

```cangjie
struct HostDiagnostics <: MobilePlatformDiagnosticsAdapter {
    func facts(): Option<MobilePlatformDiagnosticsFacts> {
        let host = // 由宿主生命周期与绘制面提供的观测。
        Some(host)
    }
}

let adapter: MobilePlatformDiagnosticsAdapter = HostDiagnostics()
let receipt = collectPlatformDiagnostics(adapter: Some(adapter))
```

适配器返回 `None` 时，收据是 `unavailable`。返回不完整事实时，宿主声明的平台族会保留，
`missing=` 会列出缺失字段。两种结果都不能被当成设备已验收。桌面三平台不传适配器即可保持
原有自动采集行为；移动端的物理设备、模拟器、生命周期和绘制后端仍需各自的宿主回执。

## 常量

| 常量 | 说明 |
|---|---|
| `COMMAND_RECORDING_PROTOCOL_VERSION` | 录制行格式版本；读方不认就拒。 |
| `REPLAY_MAX_COMMANDS` | 一次录制的命令条数上限。 |
| `REPLAY_MAX_COMMAND_BYTES` | 单条命令载荷上限。 |

## 未建的单页

上表的类型目前没有单页文件；本页就是它们的说明入口。加单页时请同时把上表的条目改回链接，
否则索引会指向不存在的目标——这类死链比没有索引更费读者的时间。

## 边界

- 诊断是**诊断**，不是产品数据协议。Draw IR 不因录制而成为公开数据格式。
- 收据不含用户文本、截图、凭据、token、私有路径、稳定设备标识、任意原生日志。
- 无自动上传路径。
- 源码适配器测试不等于移动平台运行证明；真实宿主必须提供构型、视口、生命周期和绘制后端回执。
