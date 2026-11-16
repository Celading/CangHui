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

## 设备矩阵真值（本轮）

- 本机 `devicectl` 可见 `iPad Pro (11-inch) (iPad8,3)`，但状态为 `unavailable`。
- 因此**本轮没有新增 iOS/iPadOS 真机运行、截图或安装证据**；不把模拟器、代码路径或历史记录
  当作本轮设备验收。
- iPhone/iPad 参考矩阵沿用既有交付线记录（`fa90b28` 设备分类与断点、`93ef7a5` iPad 场景壳）。

## 仍然开放

- 真机安装与画面证据：需要设备可用后重跑，并记录设备型号、系统版本与 CangHui revision。
- 真机键盘/IME 与无障碍（VoiceOver）复验：本轮只到宿主入口与框架测试，没有读屏实机结论。
- `SDL_EnterAppMainCallbacks` 的完整 iOS 宿主入口集成仍属独立工作，未在本包并入。
- 平台支持声明：在设备矩阵补齐前，iOS/iPadOS 只能表述为"源码与单测就绪，设备待验"。
