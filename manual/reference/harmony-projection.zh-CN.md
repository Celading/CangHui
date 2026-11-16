# HarmonyOS 应用投影

cuic prepare harmony 把一份规范 Cangjie 源树投影到项目内受限生成目录，并附带 CangHui 的 Ability、XComponent、输入和资源宿主模板。它不是第二份产品源码，也不接管 bundle identity、权限、签名或业务页面。

在 canghui.toml 中声明：

```toml
[harmony]
source-roots = ["src", "feature"]
exclude = ["src/desktop"]
target-package = "dev.example.app"
output = ".canghui/generated/harmony"
transforms = ["replace:package app.desktop=>package app.harmony"]
expected-frame-rate = "60,120,120"   # 可选，见下
```

### 期望帧率区间（expected-frame-rate）

默认不写，平台按系统策略决定刷新率。写了之后，生成的 XComponent 原生桥会在
surface 创建和每次变更时调用 `OH_NativeXComponent_SetExpectedFrameRateRange`
（API 11），向 RenderService 申请面板刷新区间。

- `"120"`：期望 120，允许系统空闲时回落到 60（区间等价 `60,120,120`）。
- `"120,120,120"`：显式 `min,max,expected`，锁死在 120。
- 三个数都必须是 1–1000 的整数，且满足 `min ≤ expected ≤ max`，否则 staging 直接失败。

前提与代价：

- 面板必须支持目标刷新率，可用 `hidumper -s RenderService -a screen` 的 `supportedMode` 核对；
- 120Hz 的每帧预算只有 8.33ms。**超采样应设为 1**（`WindowSpec(..., supersample: 1)`），
  默认的 2x 会把降采样解析成本抬到毫秒级，直接吃掉预算；
- 画面无变化时框架会跳过渲染，此时 RS 可能按区间下限走，这是电源策略，不是掉帧。

然后运行：

```bash
cuic prepare harmony . --json
```

若要同时材料化经过版本校验的原生 provider 包：

```bash
cuic prepare harmony . --provider /path/to/CangHUI --json
```

provider manifest、原生库及框架/provider ABI 契约会进入同一 input digest 与生成回执；
详细规则见 [Harmony provider SDK 接入](harmony-provider-sdk.zh-CN.md)；
渲染出口、版本对账与证据分级见
[HarmonyOS 端到端](harmony-end-to-end.zh-CN.md)。

只接受显式 exact replace 规则，不执行正则、脚本或任意命令。源码、资源、框架模板和 native header 都进入 inputDigest；生成树（不含自身 receipt）进入 outputDigest。相同输入的第二次运行无写入返回原回执；任一侧漂移或无 CangHui receipt 的既有目录都会拒绝覆盖。

生成模板包含：

- Ability lifecycle、安全区、系统主题与生命周期 epoch；
- XComponent/OHNativeWindow surface generation 和帧入口，复用现有 HarmonyNativeSurfaceBridge；
- 有界 pointer/key mailbox，触摸、鼠标和笔统一成带坐标空间、捕获 scale、transform revision、
  orientation revision、Surface generation、压力与接触面信息的 pointer packet；
- focus id、caret rectangle、UTF-8 composition range、selection、commit/delete/submit 输入契约；
- resources/rawfile staging，运行时由 ApplicationResources.mobileRawfile 解析。

Harmony 平台 provider 存在时仍需执行真实 Harmony 构建与设备验收。设备 IME 全覆盖、无障碍 action、产品权限和签名没有现场证据时保持 field-gated。
