# 帧记录

`FrameRecord` 是逐帧性能证据契约。它把已测量、未测量、拒绝和被拒绝的观测状态与数值绑定，
避免把未知阶段写成看似很快的零。

```cangjie
import chui.*

let duration = FrameDuration.unmeasured()
```

`FrameDuration.measured(nanos: 0)` 输出 `verified:0`。`FrameDuration.unmeasured()` 输出
`unverified`，并且不会返回数值。`refused()` 与 `rejected()` 保留各自的证据含义。

`FrameRecord.describe()` 输出稳定的 `canghui.frame.record.v1` 行格式，包含帧身份、Surface
代际、宿主时间、刷新率、deadline 结果、帧需求、后端、显示缩放、超采样、时钟来源，以及框架和
宿主阶段。

`FrameTimings.measuredFrameworkNanos()` 是部分求和。比较结果前应同时检查
`measuredFrameworkPhaseCount()` 与 `frameworkIsComplete()`。

该类型是数据契约。宿主只能根据自己实际拥有的测量构造记录。平台适配器接线前，缺失的宿主阶段
仍保持 `unverified`。
