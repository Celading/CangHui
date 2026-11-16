# HarmonyOS 端到端：谁画、谁收、谁证明

**中文** | [English](harmony-end-to-end.md)

这一页回答一个反复出现的问题：**`frame()` 到底做了什么的**，以及在 HarmonyOS 上
一颗像素是由哪一层画出来的。它给命令、预期输出、失败诊断和证据分级，不给"支持度"口号。

## 一、先看结论

- `HarmonyNativeSurfaceBridge.frame()` 只做三件事：校验参数、拒绝过期 generation、
  记录 `frameId / timestamp / frameCount`。**它不绘制，也不应该绘制。**
- 绘制有两条路径，见第三节。第一条（SDL 渲染循环）才是当前有设备证据的路径。
- 「frame() 只递增计数器」这句话本身是对的；把它当成"鸿蒙没有渲染出口"则是把
  ingress 当成了 renderer。

## 二、谁拥有什么

| 层 | 拥有 | 不拥有 |
|---|---|---|
| `Cangku/CangHui`（母框架） | `chui` / `sdl` 平台中立源码、组件契约、`NativeSurfaceRenderer` SPI、XComponent ingress C ABI、ArkTS/IME/Ability 模板、`cuic prepare harmony` | ArkTS/HAP 产品宿主、应用身份、权限、签名、像素后端 |
| `HarmonyHap/CangHUI`（provider） | SDL3 OHOS 视频后端（`OHNativeWindow`）、Vulkan `VK_OHOS_surface` 与 EGL/GLES fallback、命名空间投影（`cangjiegui_harmony.cui`）、provider pack 与 CMake 配置 | 母框架源码（只读投影）、产品模型、HAP 组装 |
| 消费端（你的应用） | 产品模型/视图、ArkTS 页面与 XComponent 宿主、输入策略、身份与权限、HAP 组装与签名、设备回执 | 母框架内部实现 |
| 设备 | 真正的像素呈现、键盘/触控/IME 的最终行为 | —— |

## 三、一颗像素的两条路径

### 路径 A：应用主循环（有设备证据）

```text
ArkTS XComponent(SURFACE)
  └─ onSurfaceCreated(surfaceId)
       └─ 消费端 native 桥：OHNativeWindow_CreateNativeWindowFromSurfaceId
            └─ 发布 SDL 全局属性（native_window / width / height / scale）
                 └─ chui.DesktopApp.run { view }        ← 产品代码在这里
                      └─ SDL3 OHOS 视频后端（provider）：Vulkan → EGL/GLES fallback
                           └─ 像素进入 OHNativeWindow（XComponent 表面）
                      └─ 每次 vsync：host.onFrame(ts, target) → ingress.frame(...)  ← 只记事实
```

`frame()` 在这条路径里是**帧时钟与代际校验**：它确认"这一帧属于当前 surface 代"，
并把时间戳记进 bridge 状态。真正的 `present` 由 SDL 渲染循环完成。

### 路径 B：Scene3D 嵌入（契约已冻结，设备待证）

```text
HarmonyXComponentScene3DHost.refresh()
  └─ 读取 bridge 的新 frame / surface revision
       └─ NativeSurfaceRenderer.draw(frame)      ← 渲染出口，由产品绑定的 renderer 实现
```

这条路径的代码在 `src/scene3d/harmony_xcomponent_scene3d_host.cj`；provider 的
`contracts/canghui-capability-matrix.json` 把生成的 native renderer 记作
`device-pending`，因此不要写成"已在设备上验证"。

## 四、版本、ABI 与摘要清单

对账日期：`2026-11-12`。数字都来自文件，不来自记忆。

| 项 | 值 | 来源 |
|---|---|---|
| 母框架版本 | `0.18.0` | `CangHui/cjpm.toml:4` |
| 母框架 HEAD（对账时） | `63a04c7`（staging 桥接 + 回执溯源） | `git -C CangHui rev-parse HEAD` |
| provider 版本 | `20260924.1` | `canghui-harmony-provider.env` |
| provider HEAD（对账时） | `420b9e61fddd0f0e131ef1c32109c35d3d0e9dbd` | `git -C HarmonyHap/CangHUI rev-parse HEAD` |
| provider 钉的母框架 commit | `cf484a5b6d5d48d4f603c536ba498acd073a9ad2` | 同上 |
| 与母框架 HEAD 的差距 | **落后 51 个提交**（cf484a5 是当前 HEAD 的祖先） | `git log --oneline cf484a5..HEAD | wc -l` |
| surface ABI | `canghui.harmony-native-surface/v1` | provider env |
| 输入 ABI | `canghui.harmony-pointer/v2` | provider env |
| 投影协议 | `canghui.harmony-projection/v1` | provider env |
| 目标 ABI | `arm64-v8a` | provider env |
| provider pack 摘要 | `chui-harmony-v1:653:1670360006` | `cuic prepare harmony` receipt |
| 样本投影 outputDigest | `chui-harmony-v1:1418:1253034869` | 同上（2026-11-09 实测） |

**这张表里最该被看见的一行是「落后 43 个提交」。** provider 的投影不是从当前母框架
HEAD 生成的；任何"当前能力"声明都应以 provider 自己的 revision 为准，而不是把母框架
HEAD 的新特性默认为已在鸿蒙验证。

## 五、从干净工作区开始的命令阶梯

工程必须自己声明框架依赖。`CANGHUI_FRAMEWORK_ROOT` 只给 CLI 内部定位框架用，**不能**替放在
框架目录之外的工程解析 `chui`；把样例拷出来用时，`cjpm.toml` 要写绝对路径：

```toml
[dependencies]
chui = { path = "/path/to/CangHui" }
```

```bash
# 0. 两个 checkout
export CANGHUI_FRAMEWORK_ROOT=/path/to/CangHui
export CANGHUI_PROVIDER=/path/to/CangHUI-provider

# 1. 准备 provider（只需一次；产物在 sdl/.sdl3-ohos/）
(cd "$CANGHUI_PROVIDER" && ./scripts/prepare-harmony.sh)

# 2. 用仓库内的 cuic（不要用 PATH 上可能过期的那个）
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" doctor harmony
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" prepare harmony . --provider "$CANGHUI_PROVIDER"

# 3. consumer build：交叉编译 + 打包（不需要 DevEco 工程）
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" stage harmony . --out dist/harmony
```

预期：

```text
Harmony projection ready (canghui.harmony-projection/v1)
Output: <绝对路径>/.canghui/generated/harmony
Receipt: {"protocol":"canghui.harmony-projection/v1", ... ,
          "limitations":["accessibility-actions-field-gated","device-ime-field-gated",
                         "signing-and-product-permissions-owned-by-consumer"]}
```

`cuic doctor harmony` 在当前 macOS 开发机上的真实结果（2026-11-09）：

| 检查 | 状态 |
|---|---|
| DevEco Studio / OpenHarmony SDK / hvigor / hdc / native clang | `ready` |
| HarmonyOS device visibility | `degraded`（没有已授权设备） |
| CangHui HarmonyOS application adapter（母仓内） | `blocked`（母仓不带 ArkTS/HAP 宿主，正是样本要补的部分） |

可运行的最小样本：[`manual/samples/harmony-xcomponent-min`](../samples/harmony-xcomponent-min/README.md)。

## 不用 DevEco 工程直接出 HAP（staging）

`cuic stage harmony` 负责 `cuic package harmony` 不做的那一半：把产品 Cangjie 源码编到
`aarch64-linux-ohos`，生成一次性 hvigor 工程（ArkTS 壳、资源、预编译 Cangjie 库），
hvigor 只负责 ArkTS 编译与 HAP 打包。

前置：OHOS 版仓颉 SDK（必须由 `CANGHUI_OHOS_CANGJIE_HOME` 或 `--toolchain` 提供，
没有隐式默认路径）、已准备的 provider pack（`CANGHUI_HARMONY_PROVIDER` 或
`--provider`）、DevEco hvigor 与 OpenHarmony sysroot（`CANGHUI_DEVECO_HOME` 或
`--deveco`）。产品需在 `canghui.toml` 声明
`entry-function = "runHarmonyApp"`（`public (Int32, Int32, Float32) -> Unit`）。

```bash
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" stage harmony . --out dist/harmony-stage
# <out>/cangjie/target/aarch64-linux-ohos/release/<pkg>/lib<pkg>.so
# <out>/<target-package>-<abi>-unsigned.hap      # abi 取自 provider pack，当前 arm64-v8a
# <out>/harmony-stage-receipt.json
```

`--out` 默认 `<project>/dist/harmony`；`--sign debug|material` 另出
`<out>/<target-package>-<abi>-<mode>.hap` 并由 `shippedArtifact` 指向它。

生成页真的实例化 surface：

```ts
XComponent({ id: 'canghui-surface', type: XComponentType.SURFACE,
             libraryname: 'canghui_surface_bridge' })
  .onLoad(() => { startApp('960', '640', '1.0') })
```

`libraryname` 让 ArkUI 加载 `libcanghui_surface_bridge.so` 并把 `OH_NativeXComponent`
交给它；生成的桥注册 surface 回调，用 provider 真正导出的 `CangHUI_OHOS_SurfacePublish`
发布窗口（销毁时 `Clear`，`Attached` 可由导出的 `surfaceState()` 读取）。桥链接
`CangHui::NativeSurface` + `ace_napi.z ace_ndk.z`，不自造 attach ABI。HAP 回读会断言
`libs/<abi>/libcanghui_surface_bridge.so` 存在。

回执记录 `prepare`/`cangjie-cross-compile`/`arkts-project`/`assembleHap`/`readback`/
`app-check` 六个阶段，并带上 `frameworkCommit`、`providerCommit`、`providerDigest`、
`targetAbi`、`toolVersions`、Cangjie 库与 HAP 的摘要、native 闭包决策表与回读/app-check 结果。

产物按设计是 unsigned；商用设备安装仍需华为签发材料（`cuic package harmony --sign material`）。
注意：staging 需要支持 `@When` 条件导入的仓颉版本；`~/.cangjie-sdk/26.0`（1.2.0-beta.rc3）
会拒绝条件导入，因此默认使用 1.1.3 HarmonyOS SDK。

## 六、失败诊断

| 现象 | 原因 | 处理 |
|---|---|---|
| `Harmony provider framework mismatch: expected 0.17.0, got 0.18.0` | `PATH` 上的 `cuic` 比框架旧 | 用 `<CangHui>/tools/cuic/bin/cuic` |
| `CangHui dependency is not resolved` | 没有 `[dependencies].chui` 也没设 `CANGHUI_FRAMEWORK_ROOT` | 二选一配上 |
| `Harmony provider artifact ... must be a regular file` | provider pack 缺件或被符号链接 | 重跑 `prepare-harmony.sh` |
| `No hdc target is currently visible` | 没有授权设备 | `hdc list targets` 后授权 |
| `arm64-v8a` 链接失败 | Cangjie SDK 缺 OHOS target 模块 | 换带 OHOS 模块的工具链 |
| staging 报 `library not found for -lSystem` | 连带链接 host 侧动态产物时缺 macOS SDK | cuic 会用 `xcrun --show-sdk-path` 注入 `SDKROOT`；无 `xcrun` 时自行 export |
| staging 卡住且无输出 | `cjpm` 并行 `--scan-dependency` 在本框架上互相堵死 | cuic 用 `-j 1` 构建 |
| `build method can have only one root node` | 生成页把 `XComponent` 直接当根节点 | 页面用 `Stack()` 包一层 |
| `undefined symbol: canghui_harmony_surface_attach` | 桥按 `CangHuiHarmonyXComponentHost.h` 写，而 pack 未导出该符号 | 只调 `CangHUI_OHOS_Surface*` |
| `frame()` 之后没有画面 | 只接了 ingress，没有起 `DesktopApp` 循环 / 没发布 SDL surface 属性 | 对照第三节路径 A |

## 七、负例清单（有设备后逐条跑）

1. 运行中销毁 surface 再重建 → 必须换新 generation，旧帧被拒。
2. 用已退休的 generation 重放一帧 → `HARMONY_BRIDGE_STALE_GENERATION`。
3. scale 传 0 或超界 → `HARMONY_BRIDGE_INVALID_ARGUMENT`。
4. 一帧进行中 resize → surface revision 变化，renderer 重新 attach。
5. 阻塞 UI 线程一整个帧周期 → 该区间无帧被接受，下一帧不得复用旧时间戳。
6. 解绑 renderer 后继续送帧 → 帧被接受但没有像素（这正是"帧事实"与"像素"的分离）。

## 八、证据分级（不要跳级）

| 级别 | 这条路径上意味着什么 | 本单状态 |
|---|---|---|
| source | 母框架/provider/样本源码与契约存在且一致 | 已过（本页与样本） |
| build | `cuic prepare harmony` 投影成功、幂等 | 已过（样本 receipt 摘要固定） |
| package | HAP 组装与签名 | **未过**（母仓不带 HAP 工程；需消费端工程） |
| device | 安装 + attach/resize/frame/draw + 取帧 | 2026-11-12 通过：用本机已有华为 debug profile 签名安装，回放与取帧在锁屏下经 `aa pre-start` 完成（尚无前台窗口验证） |
| release | 分发/商店 | 未开始 |
| owner-acceptance | 产品方验收 | 未开始 |

历史设备证据（provider 仓 `proofs/`，**不是**本 revision 的证明）：

| 记录 | 日期 | 说明 |
|---|---|---|
| `20260823-canghui-harmony-font-candidate-hivnc-device.json` | 2026-08-23 | HiVNC 设备：暗/亮像素、双向主题、触摸、Tab+Enter、Back、renderer 重入 |
| `20260824-canghui-harmony-focused-text-host-geekpda-device.json` | 2026-08-24 | GeekPDA 设备：系统 IME 提交/删除进原生 TextField |
| `20260902-canghui-provider-sdk-pack-v1.json` | 2026-09-02 | provider pack 契约与摘要；明确"未做设备回放" |
| `20260924-pihub-provider-refresh.json` | 2026-09-24 | 能力矩阵自记 `deviceReplay: pending`，历史设备行未复验 |

## 九、禁止过度声明

- 不说"母框架已完成 HarmonyOS 发行版"：母框架只有 ingress 契约与模板。
- 不把 `frame()` 计数当作渲染证明；像素证明必须来自截图或 native frame。
- 不把历史设备回执当作当前 revision 的证明（provider 自己标了 pending）。
- 不把样本的投影成功写成"已能在鸿蒙 PC 上运行"。
- 不在没有 receiver 回执的情况下声称设备级完成。

## 不依赖 DevEco 工程打 HAP

`cuic package harmony` 把一个已 staged 的模块目录打成 HAP，每个阶段单独给判定：

```bash
cuic package harmony [project] \
  --build <dir> --bundle <bundle.name> --out dist/harmony \
  [--sign none|debug|material] [--material <file>] [--device <id>] [--json]
```

- `--build` 里必须有 `module.json`；`ets/`、`libs/`、`resources/`、`resources.index`、`pack.info`
  存在时一并打包。
- `--sign none` 只产出 `<short>-all-unsigned.hap`。
- `--sign debug` 用 OpenHarmony SDK 自带调试材料（`OpenHarmony.p12`、
  `OpenHarmonyProfileDebug.pem`、`UnsgnedDebugProfileTemplate.json`），签名验证通过时报
  `verify-app-success`。
- `--sign material` 从调用方提供的 JSON 读取 `keystoreFile`、`keyAlias`、`keyPwd`、
  `keystorePwd`、`appCertFile`、`profileFile` 及可选 `signAlg`。
- `--device` 会执行 `hdc -t <id> install` 并如实记录结果。
- 命令在产物旁写 `package-receipt.json`，含 HAP 摘要、SDK/工具路径，以及
  `package`/`sign`/`verify`/`install` 四个阶段各自的判定。

整个流程直接调 SDK 命令行工具（`app_packing_tool.jar`、`hap-sign-tool.jar`、`hdc`），
不需要 hvigor，也不需要 DevEco 工程。`CANGHUI_OHOS_SDK` 覆盖 SDK 根目录，`JAVA_HOME`
覆盖 jar 所用的 JVM。

签名信任是设备属性、不是打包属性：商用 HarmonyOS 设备只认华为签发的 profile，所以本地生成的
OpenHarmony 调试 profile 能本地验签，但 `hdc install` 会以 `fail to verify pkcs7` 失败。
消费端安装需要 DevEco/AGC 签发的材料；unsigned 与 material 两个阶段不受影响。

### 把自己的产物装进设备（回放前必需）

开发机 `~/.ohos/config/` 里那些 `default_<alias>_<hash>.p7b`（配同名 `.p12`/`.cer`）都是
**华为签发**的 profile，各自钉住一个 bundle name 和一串设备 UDID，所以只要采用它的
bundle name，就能用它签自己的产物：

1. `hdc shell bm get --udid` 取设备 UDID；用
   `openssl smime -verify -noverify -inform DER -in <profile>.p7b` 解出候选 profile，
   挑一个 `bundle-info.bundle-name` 可用、且 `debug-info.device-ids` 含该设备的；
2. 把该 bundle name 写进 `[application].identifier`，照常 staging；
3. **用 hvigor 签名，不要自己调 `hap-sign-tool`**：p12 口令在加密 material cache 里，
   `keytool`/`hap-sign-tool` 打不开（`keystore password was incorrect`），hvigor 能。
   把该项目 `signingConfigs` 块拷进 staged 的 `build-profile.json5`、给 product 指向它，
   重跑 `assembleHap`，产出 `entry-default-signed.hap`；
4. `hdc -t <device> install -r entry-default-signed.hap`。

启动还要求屏幕已解锁：开发者模式下 `aa start` 会返回
`10106102 The device screen is locked during the application launch`，
`power-shell wakeup` 与 `uitest` 滑动都解不开带口令的锁屏。设备回放请安排在屏幕解锁的时段。
