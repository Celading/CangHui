# 可变字体轴

[English](font-variations.md) | **中文**

`FontVariations` 向可变字体请求一个连续的轴值——字重、光学尺寸、宽度、倾斜或斜体。
它有意与 [`FontFeature`](#与-fontfeature-的关系) 分开，而当前后端两者都不应用。本页说明
这对调用方意味着什么。

`import chui.*` 重新导出本页全部类型。

## 请求一个轴

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let requested = FontVariationSet(variations: [
        FontVariation(FontAxis.Weight, 620.0),
        FontVariation(FontAxis.OpticalSize, 17.0),
    ])
    println(requested.describe())
    println(requested.allApplied())
}
```

## 这个后端实际做了什么

每个轴都解析为 `FontAxisStatus.Unsupported`。文本后端通过平台 TTF 接口创建文本运行，
没有可变字体轴入口，所以没有任何值被应用。

这是**如实的报告**，不是占位符。依赖字重的调用方在 `allApplied()` 上得到 `false`，
可以自选回退——改用单独的粗体字面、加字号，或接受默认字重。反面做法是静默接受，
那会让标题悄悄忽略它请求的字重。

`fontAxisStatus(axis)` 不构造集合也能回答同一个问题。当你需要知道"这里能依赖这个轴吗"，
无论是否请求过它，都用这个。

## 三种状态，不是两种

| 状态 | 含义 | 谁能修 |
| --- | --- | --- |
| `Applied` | 渲染器设了该轴。 | — |
| `Unavailable` | 该值不是字体能插值的（NaN、±`Float32.Max` 及以外）。 | 调用方 |
| `Unsupported` | 后端完全没有轴入口。 | 平台 |

`Unavailable` 与 `Unsupported` 的区分很重要：畸形的值是调用方错误，报成平台限制会把一个
可修的 bug 藏到调用方改不了的东西后面。两者都是报告而非抛异常，因为缺失一个轴应该让设计降级，
而不是中止一帧。

## 轴标记与范围

`FontAxis.tag()` 返回字体 `fvar` 表用的四字符标识：

| 轴 | 标记 |
| --- | --- |
| `Weight` | `wght` |
| `OpticalSize` | `opsz` |
| `Width` | `wdth` |
| `Slant` | `slnt` |
| `Italic` | `ital` |

值是普通数字而不是强类型刻度，因为轴范围因字体而异：字重大多数字族是 100–900，
部分展示字体是 0–1000。只有读字体自身边界的渲染器才能校验一个值，所以校验归它，
而不是归一个必须猜范围的类型。

## 与 `FontFeature` 的关系

两者保持独立命名空间：

- **feature** 是字体有或没有的开关（表格数字、连字、小型大写）。
- **axis** 是可变字体插值的连续值。

合并会让"给我字重 620"和"开连字"无法区分，而失败模式也不同：缺 feature 是空操作，
超范围的轴值则是渲染器必须拒绝而不是悄悄夹断的请求。`FontVariationSet` 从不隐含任何
`FontFeature`，反之亦然。

## 限制

- 本后端不应用任何轴。`allApplied()` 只在集合为空时为 `true`。
- 本页不作任何平台声明：轴支持是文本后端的属性，不是宿主的。
- 重复的轴保留第一个值。一个轴的两个值没有定义的应用顺序，所以先写的胜出，
  而不是让迭代顺序决定。
