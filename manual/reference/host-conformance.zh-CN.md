# Host 契约一致性（Host SPI conformance）

宿主适配层通过 `chui.host` 的 SPI 接入，框架不假设"平台大概会这样"。本页把每个 SPI 的
义务、可复验证据与新增的生命周期迁移表钉在一起，供适配层自检。

## SPI 与义务

| SPI | 适配层义务 | 现有证据 |
| --- | --- | --- |
| `HostLifecycleService` | 按迁移表上报状态；重复上报同态允许 | `src/host/app_lifecycle_contract_test.cj`（新增）、`mobile_host_contracts_test.cj` |
| `HostViewportService` | 报告逻辑视口与缩放变更；surface generation 单调 | `src/host/mobile_host_contracts_test.cj`、`mobile_host_replay_test.cj` |
| `HostTouchService` | 统一为 `TouchEvent`，坐标与 id 稳定 | `src/host/mobile_host_replay_test.cj` |
| `HostSystemThemeService` | 返回 `SystemThemePreference`，变更可观察 | `src/host/mobile_host_contracts_test.cj` |
| `HostNotificationService` / `HostBackgroundTaskService` | 权限与过期回调可失败、可注销 | `src/host/mobile_application_host_test.cj` |
| `HostFilePickerService` / `HostApplicationStorage` / `HostSecureStorage` | 路径与命名空间受控，不泄敏感值 | `src/host/host_capabilities_test.cj` |
| `HostNativeSurfaceService`（图形） | 只经 provider 导出的入口发布/清除 surface | `native_surface_proxy_test.cj`、`ios_native_surface_bridge_test.cj`、`harmony_native_surface_bridge_test.cj` |
| IME | 锚点与预编辑由 `text_input_anchor` / IME defaults 决定，宿主只跟随 | `src/desktop/text_input_anchor_test.cj`、`desktop_ime_defaults_test.cj` |
| 无障碍 | 语义树 → 平台无障碍元素，文本几何按 `accessibility_*` 计算 | `src/core/semantic_runtime_test.cj`、`src/desktop/accessibility_*_test.cj` |

## 生命周期迁移表

```cangjie
public func appLifecycleTransitionAllowed(from: AppLifecycleState, to: AppLifecycleState): Bool
public func validateAppLifecycleTransition(from: AppLifecycleState, to: AppLifecycleState): Unit
```

| 从 \ 到 | Active | Inactive | Background | Suspended | Terminating |
| --- | --- | --- | --- | --- | --- |
| Launching | ✔ | ✔ | ✔ | ✘ | ✔ |
| Active | ✔(同态) | ✔ | ✔ | ✘ | ✔ |
| Inactive | ✔ | ✔(同态) | ✔ | ✔ | ✔ |
| Background | ✔ | ✔ | ✔(同态) | ✔ | ✔ |
| Suspended | ✔ | ✘ | ✔ | ✔(同态) | ✔ |
| Terminating | ✘ | ✘ | ✘ | ✘ | ✘ |

规则：

- 同态重复上报允许（系统会重发通知）；
- `Terminating` 是终态，任何"复活"都是宿主 bug，`validateAppLifecycleTransition` 抛
  `IllegalArgumentException`（消息里带 `from -> to`）；
- 不允许跳过 `Launching` 直接 `Active` 之外的状态（例如 `Launching → Suspended`）。

## 使用建议

宿主可以在启动时自检并把这几个事实记进 GuardKit：

```cangjie
if (guardKitEnabled()) {
    validateAppLifecycleTransition(previous, next)     // 失败即抛，暴露宿主问题
    recordGuardKitEvent(GuardKitKind.Lifecycle, "transition", detail: "${previous}->${next}")
}
```

## 边界

- 迁移表只描述**框架认可的边**，不替代平台文档；某平台特有的中间态应由适配层映射到最近状态。
- 本页不新增 SPI 接口；适配层实现既有接口即可。
- IME 与无障碍的义务由框架内部测试覆盖，未在本轮扩展到真机矩阵。
