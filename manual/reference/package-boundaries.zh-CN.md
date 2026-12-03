# 包边界

[English](package-boundaries.md) | **中文**

仓绘以一个核心包加一组可选模块交付。本页说明分隔它们的规则、依赖允许指向的方向，
以及每个模块归谁所有哪份许可证。

`import chui.*` 重新导出核心。可选模块是独立包，各有自己的 import。

## 规则

**可选包可以依赖核心。核心永远不依赖可选包。**

这不是风格问题。安装 `chui` 不得把视觉模块、计算后端或符号集带进一个没要它们的消费方。
如果核心依赖玻璃模块，每个产品都会被动带上它，没有消费方能退出。

`scripts/check-package-boundary.py` 读 manifest 执行这条规则，所以悄悄新增的依赖会让构建失败，
而不是靠审阅者恰好发现。

`scripts/test-package-independence.py` 另用独立 target 逐个构建可选包。它区分“源码独立构建成功”
与“被声明的外部原生供给阻塞”。Scene3D 需要
`CANGHUI_SCENE3D_BGFX_MACOS_NATIVE_DIR`；没有该目录时只检查源码，不声称独立构建完成。

## 哪些是可选

| 包 | 性质 | 依赖核心 | 可独立安装 |
| --- | --- | --- | --- |
| `packages/kit` | 设计系统与控件组合 | 是 | 是 |
| `packages/style-liquid-glass` | 可选视觉模块，实验性 | 是 | 是 |
| `packages/scene3d-bgfx` | 可选计算/渲染后端 | 是 | 源码可独立检查；需原生供给 |
| `packages/symbol-ant` | 符号集 | 是 | 是 |
| `packages/symbol-arco` | 符号集 | 是 | 是 |
| `packages/symbol-material` | 符号集 | 是 | 是 |
| `packages/gallery-components` | 画廊聚合包 | 是 | **不可，按设计** |

画廊是聚合包：它组合符号包而不是重新实现它们，所以它是唯一一个"依赖其他可选模块"
恰恰是其存在理由的模块。

Liquid Glass **可选且实验性**。它不是默认主题，不在核心依赖图内，`canghui_kit` 也不捆绑它。

## 核心拥有什么

核心保留 provider 中立的契约，以及消费方在不选外观时所需的一切：

- 控件、布局、密度、焦点与无障碍
- 宿主、输入与生命周期契约
- 通用材质契约
- 证据状态与帧记录
- 诊断契约（平台适配器在外部；契约不在）

模块拥有自己的视觉、无障碍、回退与性能证据。核心保留语义，模块交付外观。

## 依赖方向

```
        消费方应用
            |
   +--------+--------+
   |        |        |
  kit   style-liquid  symbol-*
   |        |        |
   +--------+--------+
            |
          chui（核心）
            |
           sdl
```

箭头指向被依赖方。没有从 `chui` 向上的箭头。

## 许可证归属

| 包 | 许可证 | 说明 |
| --- | --- | --- |
| `chui` 核心 | Apache-2.0 | 交付的框架本体 |
| `sdl` 绑定 | Apache-2.0，SDL 与编解码声明见 `THIRD_PARTY_NOTICES.md` | 包装原生库 |
| 可选模块 | Apache-2.0 | 与核心同等条款 |

模块不得引入核心尚未携带的许可证而不另立审计条目。`scripts/audit-license-safety.py`
会盘点闭包。

## 如何验证边界声明

```bash
python3 scripts/check-package-boundary.py
python3 scripts/test-package-independence.py
```

它打印读到的依赖图，并在下列任一情况失败：

- 核心依赖可选包；
- 可选包不依赖核心；
- 非聚合的可选包依赖另一个可选包；
- 核心源码按模块路径 import 可选包。

## 限制

- 门只读 manifest 与 import。它**不**证明某个模块在每个平台可用——那需要模块自己拥有的
  平台回执。
- 独立构建证明包自身源码与 path 依赖能隔离编译；声明为必需的原生 provider 缺失时，
  它不证明该平台的运行时可用。
- 新增可选包必须先加进门的表里，边界声明才覆盖它。
