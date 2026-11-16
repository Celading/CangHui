# 渲染后端一致性与适配器契约

CangHui 的渲染面分成两层：`GraphicsRenderPacketSink` 负责提交已编译的渲染包，
`GraphicsAdapter` 负责**协商**（能力、表面、释放）。S010 把后者的义务写成可执行的一致性
探针，并用两个独立实现证明契约不是只对某个假适配器成立。

## 契约

```cangjie
public interface GraphicsAdapter {
    func capabilities(): GraphicsAdapterCapabilities
    func select(request: GraphicsAdapterRequest, surface: GraphicsSurfaceLease): GraphicsAdapterSelection
    func release(surfaceId: String, generation: Int64): GraphicsAdapterReceipt
}
```

适配器只做协商，**不创建原生设备**；设备归 provider 所有。

## 一致性探针

```cangjie
public func runGraphicsAdapterConformance(
    adapter: GraphicsAdapter,
    lease: GraphicsSurfaceLease
): GraphicsAdapterConformanceReport
```

探针不分配设备，只用固定顺序的契约问题检查适配器：

| 检查 | 不变量 |
| --- | --- |
| `capabilities-identity` | provider/adapter 身份非空 |
| `capabilities-profile` | 必须提供 render-pipeline / sampled-texture / depth-texture |
| `capabilities-stable` | 连续两次 `capabilities()` 报告同一快照 |
| `release-before-select` | 未选择时 `release` 不得报成功，也不得崩 |
| `unsupported-requirement` | 适配器没有的能力必须回 `unsupported`（全能力适配器记 `not-applicable`） |
| `select-core3d` | 成功选择必须回同一 surface id 与 generation |
| `select-while-held` | 持有时再选不得把调用方悄悄换到别的 surface |
| `release-selected` | 已选对的释放成功 |
| `release-twice` | 同一对第二次释放必须被拒 |
| `reselected-after-release` | 释放后允许同 surface 的新 generation |

报告是只读的：

```cangjie
public class GraphicsAdapterConformanceReport {
    public let providerId / adapterId: String
    public func checkCount() / checkAt(index) / failureCount(): Int64
    public func passed(): Bool          // 至少跑过一项且全部通过
    public func toJson(): String        // canghui.graphics-adapter-conformance.v0
}
```

## 两个独立实现

- `FakeGraphicsAdapter`：确定性的 F0 适配器，不打开 GPU，用来说明协商本身；
- `SdlGraphicsAdapter`：真实 SDL 后端。`capabilities()` 的 `adapterId` 取
  `Renderer.driverName()`（`metal` / `direct3d12` / `opengles2` / `software` / `headless`），
  `sdlGraphicsBackend` 映射到可移植后端；计算能力必须由调用方用 `computeEnabled: true` 声明，
  适配器不自行宣称。表面像素超过调用方给定的 `limits` 时回 `surface-too-large`。

两者跑同一份探针，测试 `graphics_adapter_conformance_test.cj` 还额外用一个"永不拒绝"的
坏适配器证明探针会失败——否则这份检查只是装饰。

## 边界

- 探针只验证**协商**，不验证像素输出、帧时序或设备创建；这些仍由 S003 平台矩阵与各 provider
  自证。
- `SdlGraphicsAdapter` 的 limits 由调用方提供，不是设备查询结果；未知驱动名映射为
  `software` 属于保守取值，真实驱动名保留在 `adapterId` 里。
- 目前只有 SDL 与 fake 两个实现；Harmony/Windows 适配器接入时复用同一探针，不新增平行判据。
