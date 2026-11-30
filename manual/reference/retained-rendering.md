# Retained rendering（显式 opt-in）

仓绘默认每一帧重建整棵控件树。这不是疏忽，是保证：一个在 body 闭包里读普通 `var` 的调用方，
只有当每帧都重建时，他的写入才会被看见。跳过一帧就要求「所有驱动重建的东西都必须自己声明」。

本页记录 26.11 引入的显式选项，以及它**不**做什么。

## 两态，没有第三档

```cangjie
public enum RetainedPolicy {
    | Off
    | BoundedSubtree
}
```

`BoundedSubtree` 只复用节点能**证明**未变的部分。`Full`（整树保留）刻意没有名字——本轮没有
任何消费方证据支撑它的语义，没有名字就没有人能请求它。

## 默认就是关闭

`RetainedOptions()` 等价于现状：

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let options = RetainedOptions()
    if (options.enabled) { throw Exception("default must be off") }
}
```

把它交给 `DesktopApp` 才会改变行为：

```cangjie
let app = DesktopApp(spec, retainedOptions: RetainedOptions(enabled: true))
```

## 环境变量只作为过渡

26.11 之前，唯一开关是环境变量 `CANGHUI_FRAME_GRAPH`。它不出现在任何构造函数、选项类型或文档
索引里，只有读源码的人知道它存在——这不满足「可从应用配置发现」。

现在有两条规则：

| 情况 | 谁决定 |
|---|---|
| 调用方传了 `retainedOptions` | **只有它**。环境变量不能把保留重新打开 |
| 调用方没传（`None`） | 沿用历史环境变量，现有工具链不受影响 |

两条真值源会互相埋雷，所以一旦调用方给出显式选项，环境变量就不再参与。

## 账本与开关同源

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: 12, reused: 9, invalidated: 3, reason: "stale-state")
    let ledger = options.ledger()
    if (!ledger.ran) { throw Exception("retention ran") }
}
```

账本从**做决定的同一个对象**读出，而不是另开一个入口。分开的两个对象可能不一致，而一个不一致的
账本比没有账本更糟。

`ran` 与计数分开是刻意的：

| 说法 | 含义 |
|---|---|
| `ran: false`，`reason: "retention-disabled"` | 保留没跑 |
| `ran: true`，`reused: 0` | 跑了，没有可复用的 |

把前者报成后者（一串零）会让「没测」看起来像「测了没效果」。

自相矛盾的账本不会被读成好帧：`reused > eligible` 或 `reused + invalidated > eligible` 一律
标成 `inconsistent-ledger`。

## 多窗口空闲调度（opt-in）

`ManagedIdlePolicy` 决定多窗口循环是否跳过干净的一遍。默认不跳过。

```cangjie
app.run()                                        // 每一遍都渲染，与以前一致
app.run(idlePolicy: ManagedIdlePolicy(skipCleanWindows: true))  // 显式选择跳过
```

开启后会**仍然渲染**的情形：有输入到达、有 owner 工作排队、请求了帧、或这个窗口还没画过第一帧。
只有四者皆否时才跳过。

代价是真实的：开启后，任何靠「每帧重建」被发现的普通 `var` 写入都不再自动生效。选它之前请确认
你的重建都由事件驱动。

## 边界

- 本页不主张任何性能数字。单据要求配对消费方证据，本轮没有。
- 没有平台声明。保留能力是渲染器的属性，不是宿主的。
- 若 `RetainedOptions` 与 `DesktopApp` 的接线在未来版本变化，本页与 `manual/api/chui/core/index.md`
  必须同时更新。
