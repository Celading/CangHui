# iOS / iPadOS 收口

本页记录 iOS/iPadOS 交付面在框架侧的真实状态：哪些已经进入源码和测试，哪些只有代码路径，
哪些本轮没有设备证据。

## 已在源码与测试中的能力

| 能力 | 位置 | 证据 |
| --- | --- | --- |
| 宿主引导 ABI | `src/host/ios_host_bootstrap.cj` | `ios_host_bootstrap_test.cj` |
| 应用宿主（epoch/包证据/权限） | `src/host/ios_mobile_application_host.cj` | `mobile_application_host_test.cj`、新增生命周期用例 |
| 原生 surface 桥（generation/safe area/触摸/idiom） | `src/host/ios_native_surface_bridge.cj` | `ios_native_surface_bridge_test.cj`（351 行，含 stale generation、idiom 越界） |
| 控件桥 | `src/host/ios_mobile_widget_bridge.cj` | 随 `b87ebb9` 在 iOS 运行真实控件树 |
| 设备分类与断点 | `src/core/ios_device_profile.cj` | `ios_device_profile_test.cj`（Mini/Large Pad、折叠、Unspecified 诚实） |
| iPad 原生场景壳 | `src/native_scene/ios_desktop_scene.cj` | `93ef7a5` |
| 键盘/IME/无障碍入口 | 宿主 ingress（`925c6e0`） | 平台侧验证仍见下方边界 |
| 产品消费样例 | `src/native_scene/ios_product_scene.cj` | `778ff4b` |

## 本轮补齐：拒绝平台不会产生的生命周期边

`IOSMobileApplicationHostProvider.applyLifecycle` 之前只检查 epoch 单调与枚举码范围，于是一条
带新 epoch 的通知可以把状态从 `Suspended` 拉回 `Inactive`，或让 `Terminating` 复活。现在它复用
S008 的迁移表：

```cangjie
if (!appLifecycleTransitionAllowed(currentState, state)) { return false }
```

- iOS 的正常路径 `Launching → Inactive → Background → Inactive → Active` 全部通过；
- `Suspended → Inactive` 被拒，状态与 epoch 都保持不变，之后 `Suspended → Background` 仍可进；
- `Terminating` 是终态，任何后续状态都被拒；
- 同 epoch 同状态仍返回 `true`（系统会重发通知），同 epoch 换状态返回 `false`。

## 验证

```
cjpm test    -> 1310/1310（新增 4 例：正常前后台、Suspended 非法边、Terminating 终态、epoch 单调/幂等）
```

## 设备矩阵真值（2026-11-17，历史）

- 当时 `devicectl` 可见 `iPad Pro (11-inch) (iPad8,3)`，状态为 `unavailable`。
- 因此那一轮没有新增 iOS/iPadOS 真机运行、截图或安装证据；模拟器、代码路径或历史记录
  都不当作设备验收。
- iPhone/iPad 参考矩阵沿用既有交付线记录（`fa90b28` 设备分类与断点、`93ef7a5` iPad 场景壳）。

## 2026-11-19 真机证据（iPad Pro 11-inch）

| 项 | 值 |
| --- | --- |
| 设备 | `iPad Pro (11-inch)` / `iPad8,3` / `CinPadA12X` |
| 系统 | iPadOS 26.2 |
| CangHui revision | `d408746999db6b4ceaa53f8498c66a100b6eef61` |
| 工具链 | Cangjie iOS SDK `1.3.0-alpha-ios`，Xcode 16.4 |
| 安装/启动 | 开发签名的 product 样例与 surface probe 均安装并启动成功 |
| product | `passed=1`：`frames=1 renders=4 commands=17 actions=2 ime=1 accessibility=4 text_ok=1 text_layout=1`，`device=ipad-large`、`breakpoint=expanded`、`bounds=1194x834` |
| probe | `negative/input/profile/surface` 全通过：`attaches=2 resizes=2 detaches=1`、`generation=2`、`frames=55 touches=1 pointers=1 traits=4`、Metal drawable ready |
| 产物 | `asset/framework` 均为该 revision 构建；日志不含身份/UDID/profile 路径 |

复现入口：`scripts/verify-ios-static-package.sh product-device <dir>` 与
`scripts/verify-ios-static-package.sh device <dir>`（需 `CANGJIE_IOS_HOME`、设备名、
bundle id、开发签名身份与有效 profile）。原始日志与回执保存在项目集内部证据区，不入成员仓。

## 仍然开放

- **iPhone 与 iPad mini 未验证**：owner 2026-11-19 判定两者同属 compact 类、按同一行验证；
  声明的矩阵里只有 iPad Pro 11-inch 有真机结果，compact 行仍是"设备待验"；
  其它尺寸继续保持未验证，不写成支持。
- 真机后台/前台迁移：本轮回放的是 surface 与输入路径；生命周期按钮回放仍以单测为准。
- 真机读屏（VoiceOver）人工验收：未做。
- `SDL_EnterAppMainCallbacks` 的完整 iOS 宿主入口集成仍属独立工作。
- 发布签名、商店分发：未做；本轮是开发签名，不等于发布能力。
- 平台支持声明：iOS/iPadOS 目前只能表述为"iPad Pro 11-inch 真机 product+probe 通过；
  iPhone/iPad mini 未验证；发布仍排除"。
