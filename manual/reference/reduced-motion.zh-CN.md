# 减少动效策略（reduce motion）

CangHui 不自己读系统设置。宿主把平台开关（macOS
`NSWorkspace.accessibilityDisplayShouldReduceMotion`、Windows
`SPI_GETCLIENTAREAANIMATION`、GNOME `enable-animations`）解析成
`SystemMotionPreference` 上报，框架只负责**策略**，这样策略可以单测、也不需要传输面。

## 取值与解析

```cangjie
public enum SystemMotionPreference { | Standard | Reduced | Unspecified }

public func resolveReduceMotion(system: SystemMotionPreference, override!: ?Bool = None<Bool>): Bool
```

优先级：

1. 应用显式 `override` 永远优先——产品可能刻意让某个界面保留动效；
2. 未覆盖时，只有系统明确 `Reduced` 才返回 `true`；
3. `Unspecified` **不会**把产品悄悄切进减少动效模式。

把结果交给主题即可生效：

```cangjie
let reduce = resolveReduceMotion(systemMotion, override: appOverride)
ctx.theme = ctx.theme.withReduceMotion(reduce)
```

## 生效范围

- `reduceMotion=true` 时，**自动**动画（默认时长/延迟）收缩到最短；显式写了时长与延迟的
  动效仍按显式值播放，除非产品自己改；
- 组件样式可据此走无动效分支（例如 `Theme.withReduceMotion(true)` 会收起组件装饰）；
- 布局、命中测试与语义树不受影响——减少动效不改变几何。

## 平台状态

| 平台 | 状态 |
| --- | --- |
| macOS | 宿主可读 `NSWorkspace`；框架侧策略与主题已就绪，宿主接线由产品负责 |
| Windows | 宿主可读 `SPI_GETCLIENTAREAANIMATION`；同上 |
| HarmonyOS / Android / iOS | 同上，由宿主映射到枚举 |

“框架不读系统设置”是刻意选择：框架没有 UI 线程特权，也不该在发布产物里引入平台
偏好读取路径；这项工作归属于宿主适配层。

## 测试

`src/host/system_motion_test.cj` 覆盖取值名称、相等性与解析真值表（含 override 优先）；
`src/core/tokens_test.cj` / `property_animation_test.cj` 覆盖自动时长收缩与显式时长保留。
