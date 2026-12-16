[chui](../../index.md) › [chui.core](index.md) › FrameScheduleEntry

# FrameScheduleEntry

`chui.core` 包中的 public struct

一条有界帧调度观测：宿主或框架在某个 tick 上决定渲染、跳过、延后或因表面过期拒绝。

## 声明

```cangjie
public struct FrameScheduleEntry
```

## 成员

- `outcome: FrameScheduleOutcome`：本 tick 的调度结果。
- `elapsedMs: UInt64`：单调帧时钟。
- `frameId: UInt64`：帧身份。
- `demandMask: Int64`：请求该帧的原因位掩码。
- `presentedCount: ?Int64`：仅当 `presentedSource` 不是 `Unverified` 时才有数。
- `presentedSource: PresentedCountSource`：呈现场景计数的来源。
- `describe(): String`：稳定单行 `canghui.frame.schedule.v1`。

诊断默认关闭；通过 `UiContext.enableSchedulingDiagnostics` 或 `MobileWidgetRuntime.enableSchedulingDiagnostics` 开启。
