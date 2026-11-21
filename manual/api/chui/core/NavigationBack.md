# 页面导航与统一返回 `NavigationBack`

一次导航 = 一个语义意图 + 一个页面栈 + 一条可撤销的转场。触摸边缘、系统返回回调、键盘、
鼠标侧键、手柄、辅助功能和应用命令都产生同一个 `InteractionIntent(NavigateBack)`，
由同一个协调器决定谁消费、谁来动画、什么时候才真正改路由。

Android 有系统级返回手势与返回键；iOS 没有应用级返回，只有 `UINavigationController`
自带的交互转场。仓绘不是导航控制器，因此这一层由框架提供，宿主只负责把系统事件翻译成意图。

## 四层

```text
InteractionIntent  →  ApplicationBackController  →  ApplicationNavigator  →  NavigationTransitionCoordinator
（语义）              （仲裁与预览事务）              （路由与页面生命周期）      （可撤销的进度）
```

## 最小用法

```cangjie
let router = ApplicationNavigator(RouteLocation("home"))
let back = ApplicationBackController(policy: BackInputPolicy.mobile())
back.register(OverlayBackHandler(context: {=> Some(ctx)}), priority: BACK_PRIORITY_OVERLAY)
back.register(router.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR)

router.push(RouteLocation("detail"))

// 触摸：边缘按下 → 预览事务 → 跟手进度 → 提交或回弹
if (edge.pointerDown(x, y, width)) {
    let transaction = back.beginBackPreview(InteractionOrigin.Touch,
        lifecycleEpoch: epoch, surfaceGeneration: generation)
    // Some(transaction) 才播动画；None 表示没人能返回，桌面照常处理
}
let update = edge.pointerMove(x, y)
if (update.consumed) { coordinator.seek(update.progress) }
let settled = edge.pointerUp(x, y, elapsedMs)
if (settled.committed) { coordinator.finish() } else { coordinator.reverse() }

// 键盘 / 系统回调：没有真实进度，用时间轴跑同一条转场
back.dispatchBack(InteractionOrigin.Keyboard, lifecycleEpoch: epoch, surfaceGeneration: generation)
```

## 返回优先级

| 优先级 | 常量 | 谁 |
| --- | --- | --- |
| 1000 | `BACK_PRIORITY_OVERLAY` | 最上层浮层（对话框、弹出菜单） |
| 900 | `BACK_PRIORITY_EDITING` | 输入法组合 / 编辑态取消 |
| 800 | `BACK_PRIORITY_PAGE` | 当前页面局部处理器 |
| 700 | `BACK_PRIORITY_CHILD_NAVIGATOR` | 当前子栈（含 Tab 内栈） |
| 600 | `BACK_PRIORITY_PARENT_NAVIGATOR` | 父栈 |
| 0 | `BACK_PRIORITY_ROOT` | 根关闭请求 |

同优先级按注册顺序；`canHandle` 为假的层直接跳过。根页面默认只返回 `Unhandled`，
只有 `BackInputPolicy(allowRootClose: true)` 才给出 `RequestClose`。

## 编辑态与输入法

焦点文本控件在绘制那一帧声明自己拥有返回，占的正是 `BACK_PRIORITY_EDITING` 这一格：

```cangjie
// 在 draw 里，仅当控件可编辑且持有焦点
ctx.claimEditingBack(id,
    hasActiveComposition: {=> composition.active},
    cancel: {=> clearComposition()})
```

于是"第一次 Back 取消候选、第二次 Back 退页"不是一条要控件记住的规则，而是优先级顺序的
结果：`cancel` 只清掉 preedit，文档、光标、选区与撤销历史都不动；等 preedit 没了，
`EditingBackHandler` 的 `canHandle` 变假，同一个 Back 落到页处理器。

三个必须成立的边界：

- **声明每帧重来**。宿主在 `draw` 前调 `ctx.clearEditingBackClaim()`；控件没画、丢了焦点、
  被换成只读，就等于放弃这一格，不需要任何拆卸钩子，也不会留下陈旧所有者。
- **预览不提交**。`beginBackPreview` 只开事务，`update(progress)` 不动组合；只有 `Commit`
  才真的取消 preedit，`Cancel` 让用户正在写的东西原样留着。
- **迟到事件被拒**。跨 `lifecycleEpoch` / `surfaceGeneration` 的返回得到 `Rejected`，
  不会清掉新表面上的组合。

`EditingBackHandler` 是这一格的默认实现：`EditingBackHandler(context: {=> Some(ctx)})`，
按 `BACK_PRIORITY_EDITING` 注册即可。浮层仍在上层——对话框开着时返回先关对话框。

## 输入来源

| 来源 | 默认 | 进度 |
| --- | --- | --- |
| 触摸边缘 | 移动端开启（`BackInputPolicy.mobile()`） | 真实位移 |
| 键盘（Esc / Alt-Left / Cmd-[） | 桌面开启（`BackInputPolicy.desktop()`） | 时间轴 |
| 鼠标侧键 | 桌面开启 | 时间轴 |
| 手柄 B | 默认关闭 | 时间轴 |
| 系统返回 | 始终接受（Android / HarmonyOS 宿主回调） | 宿主进度 |
| 辅助功能 | 始终开启 | 时间轴 |
| 应用命令 | 始终接受 | 时间轴 |

来源只影响策略与审计；动画与路由只看意图阶段和进度。

## 手势时间与前进

识别器不再假设宿主会给出可信时间。两种用法，二选一，**显式选**：

```cangjie
// 宿主有自己的单调时钟
let recogniser = EdgeBackRecognizer(clock: hostClock)
recogniser.pointerDown(5.0, 240.0, 1200.0)
let move = recogniser.pointerMove(305.0, 240.0)
let up = recogniser.pointerUpWithClock(305.0, 240.0)

// 宿主自己量 interval（旧路径，保留）
let up2 = recogniser.pointerUp(305.0, 240.0, elapsedMs: 900)
```

`NavigationClock` 只要求 `nowMs()` 单调递增，时间原点不透明。四类坏时间一律**取消、不提交**：
零/负 interval、回退的时间戳、不前进的时钟（移动端 runtime 时钟恒为常数的经典坑）、
以及超出 `20000 pt/s` 的不可能速度。`EdgeBackUpdate.clockRejected` 会置真，宿主可据此打日志。

前进（Forward）用同一个事务机制，不再绕开：

```cangjie
let transaction = back.beginNavigationPreview(
    InteractionKind.NavigateForward, InteractionOrigin.Touch,
    progress: update.progress, lifecycleEpoch: epoch, surfaceGeneration: generation)
_ = transaction?.commit()   // 陈旧 epoch/surface 会得到 Rejected
```

`beginBackPreview` 保留，语义仍是 Back。只有 `NavigateBack` 与 `NavigateForward` 是
可逆导航；`Dismiss`/`Activate`/`Submit`/`MoveFocus` 拿不到事务（`None`），因为它们在
`Begin` 就结算，没有进度可预览。

## 指针所有权

手势从 Candidate 锁到 Tracking 的那一次更新会带 `tookPointer=true`。宿主在那一次
给产品树发**恰好一个** `UiEvent.PointerCancelled`，然后停止转发该指针后续的 move/up：

```cangjie
let arbiter = EdgePointerArbiter()
let _ = arbiter.pointerDown(pointerId)
// ... 每次移动
let handoff = arbiter.update(update.tookPointer, pointerId)
match (handoff.event) {
    case Some(event) => deliverToTree(event)   // 只会出现一次
    case None => ()
}
if (!handoff.treeMuted) { deliverToTree(moveEvent) }
```

没锁定的纵向滑动仍然属于产品树，所以滚动和点击不受影响。结算后
（`settle`/`abort`）指针交回产品树，下一次按下是干净的新序列；重复 settle 不会二次结算。

## 边缘反馈

框架给数据，产品给样式。`NavigationEdgeFeedbackSource` 持有策略（阈值、RTL、reduced motion），
产出 `NavigationEdgeFeedback`：

| 字段 | 含义 |
| --- | --- |
| `kind` | `Back` / `Forward` |
| `side` | `Leading` / `Trailing`（布局侧向，不是物理左右） |
| `progress` | 0..1，已 clamp |
| `phase` | `Tracking` / `Armed` / `Committed` / `Cancelled` |
| `target` | `Page` / `Modal` / `Sheet` |
| `armed` | 是否已过提交阈值 |
| `reducedMotion` | 是否应跳过中间帧 |
| `generation` | 表面代号，旧表面的反馈应丢弃 |

`displayProgress()` 已经处理 reduced motion：不是把动画放慢，而是 `armed` 前不画、`armed` 后
直接到 1。RTL 用 `physicallyOnLeft(side)` 判断物理侧——直接写死左边缘是个只在 LTR 测试里
看不出来的 bug。`allowsGesture(overlayOpen:hasDestination:)` 统一了另外两条：浮层开着时不给
反馈（浮层先吃 Back），没有目标路由时也不给（Forward 无条目就不该出现可触发的暗示）。

## 预览事务

`Begin` 申请所有权，`Update(progress)` 只推进视觉，`Commit` 才改路由，`Cancel` 恢复。
`Commit` 恰好一次，重复调用返回第一次结果；跨 `lifecycleEpoch` 或 `surfaceGeneration`
的迟到事件得到 `Rejected`，不会改到新页面。

## 页面生命周期

```text
Created → Entering → Active
Active → Leaving → Covered        （被压栈）
Covered → Entering → Active       （返回后重新可见）
Covered/Retained → Disposed       （被 pop / reset / dismiss）
Active ↔ Suspended                （宿主前后台）
```

`RouteScope` 持有页面状态：组件重建不影响它，只有路由被销毁时才 `release()`。
预测进度期间不得做不可逆业务提交——网络、写文件、播放切换都应绑定到 `Commit`。

## 路由树

- `push` 压栈并覆盖当前页；`pop` 销毁栈顶并恢复上一页；
- `replace` 原地换页；`reset` 销毁整棵子树；
- `present` / `dismiss` 打开与关闭 Modal / Sheet（父页面保持 Active）；
- `addTab` / `selectTab(id)` 维护互不干扰的 Tab 栈；
- 返回先关 Modal/Sheet，再 pop 栈顶，最后才落到父层与根。

## 边缘手势

- 只在 leading edge（默认 20pt）内起手；RTL 由 `leadingEdge: false` 镜像；
- 第一次决定方向时上锁：纵向优先则整段手势放弃；
- 上锁前不抢指针，横向列表与拖拽控件仍有优先权；
- `progress = 位移 / 可用宽度`，松手时按 35% 距离或 500pt/s 速度决定提交；
- `PointerCancelled`、失焦、旋转、surface 换代一律 `cancel()`。

## 深链

```cangjie
shell.registerNavigationLink(NavigationRequest(
    "demo://app/library", RouteLocation("library"), NavigationLinkMode.Push))
let request = shell.resolveDeepLink("demo://app/library")   // ?NavigationRequest
router.apply(request)                                        // Push / Replace / Reset
```

只做精确 URI 匹配：没有前缀、通配或隐式构造。旧的 `AppDeepLinkRoute(uri, actionId)` 行为不变，
`resolveDeepLink` 只回答路由目标，应用自行决定走 Action 还是页面。

## 平台能力

`ApplicationShell.navigationCapability()` 返回 provider 声明的 `NavigationCapability`：
`NativePredictiveBack`、`HostInteractiveTransition`、`TouchFallback`、`KeyboardAndMouse`、
`Unsupported`。provider 不实现可选的 `SystemShellNavigationProvider` 时报告 `Unsupported`，
旧 provider 不需要改代码。

## 边界

- 源码与 headless 回放只证明语义，**不构成平台支持结论**；
- 每个平台（Android 预测返回、iOS 交互转场、HarmonyOS 宿主回调、macOS/Windows 键鼠）
  需要各自的真实回执或显式缺失声明；
- 根页面默认不关闭应用；辅助功能始终有一条非手势路径。
