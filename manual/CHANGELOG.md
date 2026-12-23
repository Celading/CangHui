# CangHui Changelog

本 changelog 只记录开发者可观察的公开变化。

## Unreleased — sdl IYUV 流式纹理

- `sdl` 新增平面 IYUV（YUV420P）流式纹理：`Renderer.createStreamingYuv420pTexture(pixelWidth, pixelHeight)`、
  `Texture.updateYuv420p(yuv: Array<UInt8>)` 与三平面指针重载，配套 `SDL_UpdateYUVTexture` FFI 与
  `SDL_PIXELFORMAT_IYUV`。
- 宽高必须为正偶数；空指针、pitch 不足、缓冲区小于 W*H*3/2 抛出 `CuiException`。RGBA32 与 YUV420P
  流式纹理的更新方法互斥，混用会报错。既有 RGBA32 API 不变。

## Unreleased — 原生内录（CANGHUI_RECORD_PIPE / cuic prntrec）

- 桌面宿主层新增单进程原生内录：`CANGHUI_RECORD_PIPE`（输出 MP4 路径）、`CANGHUI_RECORD_FPS`
  （默认 30，限幅 1..120）、`CANGHUI_RECORD_FRAMES`（默认 FPS*4，限幅 1..36000）。每帧裸 RGBA
  字节经管道直写 `ffmpeg`（H.264 MP4，零 PNG 落盘），虚拟固定步长 `deltaMs = 1000/FPS`，
  录满后关闭管道等 `moov` 写完再退出。
- 新增 `chui.desktop.DesktopRecordPipe`；`sdl.Renderer.captureRgba()` 与 `sdl.Surface.rgbaBytes()`
  读回紧凑 RGBA32 字节（非 RGBA32 表面先转换，跨驱动一致）。
- `cuic prntrec --app <exe> --out <file.mp4> [--fps] [--duration|--frames] [-- <app args>]`。
- POSIX（macOS/Linux）支持；Windows 未接入。`offscreen` 驱动在无 GL 上下文的主机不可用，
  无头录制请用 `SDL_VIDEODRIVER=dummy`。

## Unreleased — TextArea SoftWrap 折行缓存与测量

- `TextArea` 的 SoftWrap 视觉行新增按显示修订、布局宽度和字体环境键的有界缓存（每编辑器 4 个宽度）；
  `layout`/`draw` 与 `visualLines`/`visualLineForOffset`/`visualOffsetForPoint` 共享缓存，静态帧不再重复折行。
- `TextAreaWrapLayout` 增加整行快路径（整行不超宽直接单行）与超宽行按字素边界的二分断行；
  `rowForOffset`/`hit` 改为二分查找。不改变公开 API、绑定文本或软换行语义。

## Unreleased — CI 证据与两条道

- 新增 `scripts/ci-receipt.py`：每次 CI 产出机器可读回执（工具链、base revision、逐步退出码与
  耗时、测试总数、产物 SHA-256、跳过原因、版本通道）。hosted 两个作业以
  `if-no-files-found: error` 上传回执，绿作业没有证据就是红的。
- 新增 `scripts/ci-audit.sh`（fork-safe 快速道）与 `scripts/test-ci-parity.py`：两条道的检查
  不能静默漂移，只为工具链/产物依赖的检查逐条登记 local-only 理由。
- `ci.sh` 自备 `SDKROOT`、开跑删除旧回执、只有走完最后一步才写回执；所有编译 `-j 1`，
  规避 cjc 依赖导出死锁（`DumpDepPackage` 管道阻塞）。
- `tools/cuic/scripts/test-cli.sh` 改为临时 root 自备 CLI，不再依赖仓库根 `bin/cuic`。
- 新增 `manual/reference/ci-evidence{,.zh-CN}.md`。

## 26.0.0 (2026-11-18) — SDK 26 preview 版本线

- 版本线改为 **CangHui SDK 26 preview**：`cjpm.toml` 与全部镜像记为 `26.0.0`。
  不写成 `26.0.0-preview` 是实测约束——`cjpm check` 拒绝 semver 预发布串
  （`the 'version' field ... is wrong, the example is '1.0.0'`）。
- 阶段、通道与时间戳改由 `version-channel.toml` 声明、`scripts/version-channel.py` 合成：
  `26.0.0-preview.static.<YYMMDDhhmmss>`（冻结交付）与 `26.0.0-preview.nightly.<YYMMDDhhmmss>`
  （每次构建）。
- `manual/reference/version-policy{,.zh-CN}.md` 改写为 ADR：记录 owner 2026-11-18 决定、
  工具链约束、通道规则、版本镜像清单与不升级理由模板。
- 无公开 API、ABI 或行为变更；本节只改版本口径。

## Unreleased — Frameless launcher composition

- `TextField.plain()` 保留文本、选择、光标、输入法和语义，只省略内建输入框表面；
  `DesktopApp.setWindowSize(width, height)` 允许数据驱动的界面模态同步调整原生窗口。
- 手册补充数据模态驱动的布局模式、`LazyColumn` 完整行盒预算和标签行纵向伸展陷阱，
  避免选中背景与文字内容错位。
  Add chrome-free text fields and owned-window resizing for data-driven launcher modes.
  Document lazy-row line-box budgeting and the stretched-label-row failure mode.

## Unreleased — Public API consumer compatibility

- Complete root exports for measured TextArea rows, rich pointer normalization,
  bounded input bridges, external frame providers, and Symbol painter callbacks.
- Add optional `TreeNode.symbol` with explicit precedence and shared missing
  fallback while preserving legacy `icon` construction and drawing.
- Add an independently compiled public API consumer to local CI.

## Unreleased

- Native design captures retain bounded soft-fill coverage meshes from the actual draw cache.
  Headless probes keep native allocation optional, and design refreshes reuse existing font/profile identities.

- Native recording can be enabled on an owned Renderer and borrowed by ComponentProbe.
  Export actual text measurements/origins and preserve rectangle geometry separately from stroke width.
  Motion Studio adds native design observations and source-checked editable candidate generation.


- 新增公开 MotionValue、EaseOutBounce 与透明的上下文 Canvas；绘制异常恢复 Canvas 裁剪。
  Add a retained interruptible scalar, bounce easing and contextual transparent Canvas drawing.
- 可选 Kit 增加回弹、精确滚动数字与终端扫描、被动焦点柔光、错峰编排和细线档案五类配方，
  配套亮暗色与减少动效的 Motion Studio。见 [视觉动效](reference/motion-studies.md)。


- 修复 Label / RichText 在同名字体重新注册或渲染环境变化后仍复用旧宽度与换行的问题。

- TextArea 继承字体族、字号与样式，测量、绘制、换行、命中、选区和输入法锚点共用字体参数。
- 新增 TextArea.lineHeight(Length) 最小行距；大字号扩大行格，字体变化更新滚动与布局缓存。

- 修复 TextArea 软换行光标占满整行、超出文字高度的问题：光标绘制与输入法候选锚点
  共同使用字体度量，保留原行距、输入、选区和撤销事务。
  Size the soft-wrapped TextArea caret and IME anchor from the rendered font metrics,
  preserving row spacing, native input, selection and undo transactions.

- 新增 `ControlDensity` 与共享 `ButtonLayoutStyle` 配方，统一 `Compact`/`Comfortable`/`Touch`
  的按钮和图标按钮命中尺寸；`Button`、`IconButton` 支持按密度、内容留白、最小控件尺寸和图标尺寸
  明确还原原型。`IconButton` 可直接使用 `SymbolName`，手册与 UI Health 审计补充密度选择、原型落地
  和已有 Symbol 优先规则。
  Add shared `ControlDensity` and `ButtonLayoutStyle` recipes for stable `Compact`/`Comfortable`/`Touch`
  hit targets. `Button` and `IconButton` now expose explicit density, padding, minimum-size and icon-size
  controls for prototype translation; `IconButton` accepts `SymbolName`, with manual and UI Health guidance
  for density selection and reusing registered Symbols.

- TextArea 预编辑期间的 Enter 不再插入换行；TextField/TextArea 的组合提交与前后
  普通打字分开撤销，TextArea 无历史时撤销/重做也会清空预编辑。
  Keep Enter from inserting a newline during TextArea preedit. Isolate IME commits from
  adjacent typing undo groups, and clear TextArea preedit even when undo/redo history is empty.

- ApplicationResources 的规范路径归属比较适配 Windows 分隔符及文件系统根，
  保留大小写、Unicode 与原始回执路径。声明拒绝含糊路径，解析拒绝目录、链接根与链接父级；
  缺失文件仍按根顺序回退。详见 [应用资源边界](reference/application-resources.zh-CN.md)。
  Compare canonical resource paths with platform-aware separators and filesystem-root handling,
  preserving case, Unicode and receipt paths. Reject ambiguous declarations, directories and
  linked roots or parents while retaining ordered fallback for missing files.

- ScrollView 可显式配置横向内容宽度，纵向溢出自动启用；嵌套滚轮优先交给子视口，
  零增量和到达边界的输入继续传递。可选内容拖动锁定单轴并取消子按钮点击。
  Add explicit horizontal content width with automatic vertical overflow, child-first
  nested wheel routing and opt-in axis-locked content dragging without accidental clicks.
  See [adaptive scrolling](guide/how-to/adaptive-scrolling.md).

- Windows SDL 生命周期现在自动持有原生线程租约，防止仓颉线程迁移后 IME/窗口操作触发 owner 异常。
  保留嵌套计数、错线程释放拒绝和外部绑定所有权；后台任务仍并发执行。
  Hold a native-thread lease across the Windows SDL lifecycle to prevent owner violations after
  scheduler migration, preserving nested scopes, external ownership and background concurrency.

- Button/IconButton、InteractionSurface、Checkbox、Switch/RadioButton 不再把 Enter/Space
  系统连发当作多次激活；Slider/RadioButton 仅在选值变化时写回绑定，方向键连续调节保留。
  Ignore keyboard auto-repeat for discrete Enter/Space activation. Avoid redundant Slider and
  RadioButton binding writes while preserving directional-key repeat and explicit State notifications.

- Slider 构造范围与 `range()` 一致地支持反向上下界；离散步长不能整除范围时仍可取到上限，
  从上限反向时回到相邻刻度。补齐聚焦后的 Home/End，并更新可检查的快捷键语义。
  Normalize reversed Slider constructor bounds, keep inclusive endpoints reachable with uneven steps,
  return to the adjacent tick from the upper endpoint, and support focused Home/End navigation.

- 修复 `animateProperties` 连续跨帧改向时停在起点的问题；尺寸、颜色与命中布局持续推进，
  保留同帧只推进一次、静止后启动、显式延迟重启和减弱动效策略。
  Fix stalled property animations when targets change every frame. Geometry, color and hit
  testing keep advancing without double-stepping a frame or consuming idle time on a new transition.

- CUIC 增加离线 Windows 安装版与便携版 EXE 打包，使用私有 `canghui-package`
  引擎并保留 NSIS 底层许可。可选 Honor 成对格式混淆不改 PE 头或 CRC，也不保证
  内容不可提取。便携缓存使用系统临时目录并在退出时尽力清理；Windows 真机运行、
  完整运行时依赖和签名仍需单独验收。详见 [Windows 打包](reference/windows-installer.zh-CN.md)。
  Add offline Windows installer and portable EXE packaging through the private
  `canghui-package` engine, retaining NSIS licensing. Optional paired Honor format
  obfuscation preserves PE headers and CRC; it is not encryption or unextractability.
  Portable files use OS temporary storage with best-effort exit cleanup. Windows field
  execution, runtime dependency closure and signing require separate acceptance.

- macOS SDL 生命周期自动持有 `DesktopThreadLease`；窗口创建前有阻塞初始化时，
  可在 `main` 入口显式持有租约。保留线程归属检查与后台并发；实现使用 CJNative
  内部接口，升级运行时必须重新验证，不扩大其他平台支持声明。
  Add a macOS native-thread lease around the SDL lifecycle, with an explicit entry
  scope for blocking startup. Owner checks and background concurrency remain intact.
  The adapter uses internal CJNative APIs and needs runtime-version revalidation;
  it does not extend support claims on other platforms.
  See [desktop thread ownership](reference/desktop-thread-owner.zh-CN.md).

- 桌面窗口新增透明创建选项和运行时圆角调节/回执；macOS Shell 接通显式应用图标、
  About 图标与可显示/隐藏的原生状态项，复用现有 Action 队列。macOS 打包支持方形 PNG
  转多尺寸 ICNS。增加 [macos-shell 示例](../examples/macos-shell/)。
  Add transparent-window opt-in and runtime corner-radius updates/receipts. The macOS
  shell supports explicit application/About icons and visible/hidden native status items
  through existing actions. macOS packaging converts square PNG icons to multi-size ICNS.

- 明确基础样式与可选 Kit 边界；两个现有设计包支持带许可、来源哈希的选择性源码导出，
  升级仅输出新目录，不覆盖应用自改源码。增加同业务基础/Editorial/Glass 对照与交互回归。
  Clarify base-style and optional Kit ownership. Both existing packs support licensed,
  hash-recorded owned-source export into new directories only. A shared-workflow example
  compares base, Editorial and Glass without replacing input or focus handling.
  See [basic styles and Kits](reference/basic-styles-and-kits.md).
  同时加深基础浅色主题 danger，使默认页面背景上的普通错误文字达到 4.5:1。
  Darken the base light danger role to meet 4.5:1 for normal error text on its stock page background.
  修复 Label 显式换行与自动折行组合时的重叠，保留 CR/LF/CRLF、空行与末行省略。
  Fix overlapping Label lines when hard breaks and wrapping combine, preserving CR/LF/CRLF,
  empty paragraphs and line-limit ellipsis.

- 网络资源新增可注入的流式传输接口、有界临时文件会话、取消/失败清理及网络图片入口。
  复用UI任务提交，核心不强制依赖HTTP框架；提供Ignite适配示例，默认不隐式联网。
  Network resources gain an injectable streaming transport, bounded temporary-file ownership,
  cooperative cancellation and ImageView integration. The core stays HTTP-framework independent;
  an opt-in Ignite adapter recipe is included. See [network resources](reference/network-resources.md).

- 图片缓存增加按渲染器归属的字节/条目预算、LRU 和窗口关闭回收，PNG/BMP 在解码前
  检查尺寸及工作量；可配置预算并读取托管堆/纹理估算。RGBA 上传去掉显式逐字节副本，
  修复行宽计算溢出。详见[图片内存与帧池](reference/image-memory.md)。
  Image caches now have per-renderer budgets, LRU eviction and owner-close cleanup.
  PNG/BMP decoding checks admission limits; scoped RGBA upload removes the explicit
  staging copy and checks row width without Int32 overflow. Memory figures are estimates,
  not a process/GPU hard cap or a guarantee against every out-of-memory condition.

- CUIC Windows 打包可通过 `--executable` 将已构建的未签名 EXE 复制为 GUI 子系统
  应用，保留运行时入口；`--console` 生成诊断副本。原文件不变，已含嵌入签名、
  非应用/无效 PE 和输出覆盖被拒绝。DLL、资源编译、签名与 Windows 实机验收仍独立。
  Windows packaging accepts an existing unsigned EXE, preserves its runtime entry
  and defaults to a GUI-subsystem copy; `--console` retains a diagnostic console.
  Runtime DLLs, resource compilation, signing and Windows field acceptance remain separate.

## 0.18.0 (2026-09-10)

- 配套源码 CLI 升至 `cuic 0.7.0`，汇总下列增量能力。版本更新不代表已安装 SDK
  自动升级、签名分发或所有平台验收完成。默认远程模板继续固定已公开的 `chui 0.17.0`
  基线；使用本次能力需显式选择本版本源码或经过核验的对应 SDK。
  Source CLI advances to `cuic 0.7.0`; installed SDKs and platform/distribution
  acceptance remain separate. The default remote template retains its published
  `chui 0.17.0` baseline; opt into this source version to consume new APIs.
- 新增 `TextField.onSubmit`，仅对聚焦且可编辑控件响应非重复 Enter，不提交输入法
  预编辑；`LazyColumn.onReachEnd` 在帧事件去重通知，支持 loading/hasMore/revision。
  六类滚动控件可选择额外内容留白，默认布局不变。主题切换支持反向缩圈并尊重减少动态效果。
  Add focus-safe submission, retained frame-time incremental loading, opt-in
  scrollbar spacing and reverse theme reveals with reduced-motion handling.
- `Widget.captureKeyboard` 提供默认关闭的焦点按键捕获，保留弹层优先、Ctrl+Tab
  退出和失焦/移除/窗口切换的释放规则；不合成文本或读取剪贴板。
  Opt-in focused keyboard capture preserves overlay priority and a reserved escape;
  text/IME and clipboard policy remain separate.
- Harmony provider 包的 frameworkVersion 必须匹配 `0.18.0`；旧包需由 provider
  方基于对应源码重新验证生成，不能只修改清单标签。ABI 标识不变。
  Harmony provider packs must be rebuilt and verified against this framework
  version; relabeling an older pack is not compatibility proof. ABI IDs are unchanged.

- Linux 源码 SDK 接通配对初始化／构建与自动运行包组装，保留目标、编译器、glibc、
  全文件校验；按应用实际依赖选择已声明库，未声明库拒绝。Linux 模板不再传 macOS
  链接参数；普通源码工程默认仍只生成打包输入树。
  Enable paired Linux SDK consumption and declared dependency selection without changing source-project packaging defaults.

- 增加 Linux 精确提交 SDK 候选导出：复用配对 CUIC 构建，显式哈希原生输入、
  完整库集合 ELF 审计、普通文件 SDL 链接副本、可搬迁资产清单与许可原文。
  候选导出不等于应用消费流程通过或桌面安装验收。
  Export exact-revision Linux SDK candidates with audited explicit native inputs; export is not consumer acceptance.

- SDK 预检区分 macOS 系统版本与 Linux glibc 要求，跨平台同提交不再误报 CUIC 配对；
  兼容既有 macOS v1 清单。Linux v2 支持预检、候选导出及配对工具消费。
  Add target-aware SDK inspection and comparison without implying Linux SDK execution support.

- Linux `cuic package build` 增加可选 `--runtime-manifest`，按哈希固定的显式清单
  携带原生库、启动字体和许可原文，并将复制后的 ELF 重定位到包内路径。
  默认仍只生成输入树，组装成功不代表已运行、可合法再分发或完成桌面安装。
  Add opt-in same-host Linux runtime assembly with pinned inputs and relocatable launchers.

- 增加 Linux 运行包 ELF 元数据审计脚本和 CI 回归，检查显式依赖、架构、
  glibc 要求与包内搜索路径；不执行载荷，也不将检查通过等同于运行／分发认证。
  Add a non-executing Linux runtime dependency audit, separate from packaging and launch proof.

- SDL 文本引擎在无系统字体的环境中可用现有应用／随包字体链初始化，
  不再要求先安装系统字体；逐段字体优先级不变，无可用字体时仍明确失败。
  Bootstrap SDL text from existing application/bundled faces on fontless hosts.

- Linux 桌面入口使用稳定 `application.identifier` 作为启动名，保留显示名，
  避免名称中的 `%f` 被展开。安装脚本应以 identifier 命名可执行文件或启动器。
  Linux desktop launchers now use the validated identifier, independently of display names.

- `ApplicationShell.setBadge` 通过可选 Provider 接到 macOS Dock，支持挂载前排队、
  清除与卸载恢复；保留不同的外部新值，不修改图标或 SDL delegate。Headless 仅记录，
  旧 Provider 无需新增必选方法。Add optional native Dock badges with lifecycle-safe restoration.

- `DesktopApplication.rememberTaskScope` 为每个托管窗口绑定独立任务队列；视图卸载、
  构建回滚和窗口关闭取消旧结果，提交回调关闭窗口后不再绘制已释放的窗口。
  Managed windows now reuse view-owned task scopes with isolated queues and safe callback-driven closure.

- `DesktopApplication.syncWindow(id)` 显式等待单个窗口的原生状态并刷新实测尺寸，
  修复多窗口验收将 Linux 异步调整尺寸当成即时完成的假设；普通尺寸请求不增加阻塞。
  Add an explicit managed-window synchronization barrier without blocking normal resize requests.

- Linux 的 CUIC `doctor` 和构建前置检查统一要求 SDL 3.4.0 或更高版本，
  在编译前拒绝缺少当前绑定函数的旧库。
  Linux doctor and bootstrap now reject SDL versions below 3.4.0 before compilation.

- `cuic prepare harmony` 在读取 provider 清单、载荷、源文件、资源和生成缓存前
  拒绝 FIFO 等特殊文件，避免等待外部写入者；普通文件和无变化重放保持不变。
  Reject special files before Harmony projection reads, including cached output,
  so named pipes cannot leave preparation waiting for a writer.

- 新增 `rememberUiTaskScope`，沿用 Keyed/StateStore 保留视图任务，成功卸载、回滚
  新条目和清空时自动取消；不关闭共享 UI 队列，也不改变普通 remembered state 的所有权。
  DesktopApp 通过 `rememberTaskScope` 安全绑定内部队列，修正文档中不存在的队列 getter。

- 应用打包指南区分源码 SDK 携带依赖与普通源码工程，并补充 macOS bundle 图标、
  现有 `setWindowIcon` 用法及恢复时保留独立图像数据的说明；未新增图标 API。

- macOS CI 与 full-build 指引只使用准备好的 SDL 动态库目录，避免宽泛 Homebrew
  搜索路径覆盖系统图像库、导致 CoreText 彩色 emoji 绘制崩溃；不修改全局环境。

- 新增显式 `desktopApplicationShell`：macOS 原生菜单、About 名称/版本及窗口命令。
  单／多窗口应用管理挂载、队列派发和卸载恢复，未绑定动作禁用，旧菜单动作失效。
  默认 Headless 不变；图标、Dock、通知与其他平台原生 Shell 不包含在本次实现内。

- CUIC debug shell 使用当前执行上下文的已验证原生缓存，修复离线 SDK 应用启动时
  仍查找旧源码树动态库目录的问题；release 控制通道仍关闭。

- 源码 SDK 补齐框架及上游版权说明，并通过已有许可证目录随 macOS 应用打包携带。

- 源码 SDK 校验在读取哈希前拒绝非普通载荷，修复命名管道可导致校验持续等待的问题。

- ASCII 按控件当前声明的语义动作给出聚焦、激活、增减、取消提示，滑块和排序握点
  不再套用中心点击。禁用控件不提供回放提示，歧义或不能安全解析的焦点 ID 不生成命令。

- CUIC `build`／`test` 支持并实际传递 `--mode release|debug`（默认 release），
  拒绝多余或错误参数。此前尾随模式选项被忽略，旧 `test --mode debug` 成功记录
  不能证明 debug 测试已经执行；需要用匹配的新工具重跑。

- ReorderableList 握点加入稳定焦点与语义信息，支持键盘／手柄抓取、预览、提交和取消。
  提供逐行无障碍名称；键列表变化或交互失效时取消旧事务，避免旧下标提交到另一项。
  应用继续持有并更新数据；实际手柄与系统读屏需分别验收。

- 指针取消不再转换为成功松手：按钮不误激活、拖动不误提交，重排预览可取消。
  单／多窗口失焦或输入变换更新先通知当前交互，再清理按压与捕获；CUIC debug
  shell/probe 支持 `cancel` 回放。系统触摸取消仍需各平台实测。

- 修复桌面 `cuic prnt --mode debug` 忽略构建模式的问题：现在构建并启动指定
  profile；默认仍为 release，缺失目标时不会改用另一种构建。

- 桌面 IME 锚点只在平台接受后缓存；暂时失败会在后续绘制时重试，失去文本锚点、
  窗口焦点切换或缩放更新后重新提交。单／多窗口各自管理，不再把失败记成成功。

- macOS 原生排版预览接入 `TextArea`：整行着色绘制、命中、光标、选区、装饰、
  预编辑与视觉方向键共用排版请求；最大宽度按真实字体／栅格环境缓存。修复同
  修订号的不同装饰快照被误复用。默认 SDL 不变，系统 IME／读屏仍待验证。
- `TextArea` 聚焦且视口宽高改变时重新显示光标，修复缩小编辑区后不动的光标被裁切；
  预编辑同样生效，普通重绘与仅移动控件不会覆盖手动滚动。
- 修正入门指南与 Agent UI skill 的 `doctor` 示例：项目目录使用 `--project .`，
  不能作为第二个位置参数。CLI 参数与默认当前目录行为不变。
- `TextArea` 预编辑改为临时显示替换，不再叠画被替换的原文；跨行合并、滚动跟随、
  装饰偏移和点击回映射一起更新。正式文本、语义值、提交与撤销的字节偏移保持不变。
- 澄清原生着色范围与编辑光标的转换区别：着色保留精确码点边界，不能用字素
  取整改变范围；字体说明不再将内部编码类型写成可供外部编辑器引用的 API。
  SDL 组合输入已有接线，系统输入法实测仍待完成。
- 原生像素验证与 BMP 截图共用仓颉读回方法和已有 Surface 所有权，避免已观察到的
  macOS 测试 FFI 回栈崩溃；保存抛出异常时也释放表面，headless 截图仍为空操作。
  这不是仓颉编译器／运行时修复，也不代表全部原生调用已通过稳定性认证。
- macOS 原生排版预览新增不可变着色行请求：默认颜色及 UTF-16 范围与绘制、
  测量、命中和光标／选区几何共享原有缓存；TextArea 已使用此接口。
  不支持的后端和样式明确返回不可用，不以另一套度量偷偷绘制。
- `TextArea` 预编辑中的 CRLF 压成空格时，同步转换输入法选区的显示偏移，修复
  候选框锚点向后错位。原始预编辑、提交文本与撤销记录不变。
- Debug UI 脚本失败不再发出成功完成回执：停止后续命令并从应用运行循环传播异常，
  保留资源清理。命名键接受 ASCII 大小写，错误回执完整转义 JSON 控制字符；发布版仍无此通道。
- 自定义渲染宿主可显式启用 macOS CoreText 排版预览：普通／粗体的度量、像素及
  内部光标几何来自同一原生 line，支持系统字体回退和彩色 emoji；默认 SDL_ttf
  不变。`DesktopApp` 可在首次 `run` 前启用；`TextField` 的点击、光标、分离选区和视觉
  左右键复用整行几何，仍保持 UTF-8 字素边界。样式限制、栅格上限及尚未连接的
  原生组合输入／无障碍见[字体说明](reference/fonts.zh-CN.md)。
- 显式 `.probe()` 现在补齐同一标准控件的缺失语义，不再丢失标签、动作说明和焦点序号，
  也不生成重复动作节点。真实状态／动作归属与密码保护不接受描述字段覆盖。
- Debug probe 的 `focus id` 支持单控件 probe ID 与真实焦点 key 不同的情况；只使用控件
  自身的焦点归属，拒绝禁用、失效、同名冲突及描述字段伪造的目标，保持浮层焦点边界。
- `prntx` 修复 TextArea 焦点语义重复字段，保留真实焦点状态；诊断输出增加严重程度和
  证据来源。UI-health 只将标准紧凑控件应用于过高判断，焦点冲突使用显式 `focusOrder`，
  不把文件卡片高度或结构序号当成布局错误。
- CUIC 构建与运行子进程同步工作目录和 `PWD`，修复从项目外启动时编译期宏读取错误
  清单的问题；probe/kMode 复用应用启动器的仓颉运行时路径，支持未内嵌 runtime rpath 的消费者。
- 新增只读 `cuic sdk verify/compare`：升级前检查完整性、框架/Kit 包身份和候选差异，
  不自动改依赖，也不把版本大小或校验和通过当成运行兼容证明。SDK 构建与导出改为
  精确核对编译器版本及目标，拒绝非法版本字段和不一致的包声明。
- CUIC 默认欢迎页补齐共享状态和 `welcome.main` probe，移除模板写死的 1.5 倍缩放。
  本地依赖路径在生成时解析，禁止在不可变源码 SDK 内创建应用。
- Probe/kMode 直接运行已构建的 debug target，复用已准备的原生库目录，并在会话结束前
  保持 target 锁；不再二次调用 `cjpm run` 构建另一份程序。
- `Widget.animateProperties(key[, spec])` 可为调用前的尺寸/约束、padding、背景和边框
  修饰器添加属性驱动动画；首次放置立即生效，中途改向保持连续，布局和命中区域同步。
- `Button` / `IconButton` 可直接配置 `GestureHandlers`；长按等待持续续帧，拖拽不误触
  长按，稳定键重建保留手势状态，禁用或失焦时取消捕获。
- 可选 `canghui_kit` 提供选择卡、设置开关行、步骤、显式控件密度与三种响应式入口结构；
  `examples/kit-workbench` 可独立构建并通过 probe / prnt 验证。
- `TextField` 现在一致消费继承的字号、字族与字体样式；水平跟随、点击定位、
  选区、光标、placeholder 与值绘制共享同一组字体度量，默认 15 fp、固定标准控件高和
  secure-entry UTF-8 字节偏移语义保持不变。
- 新增统一 rich pointer 坐标合同和动态 DPI 事务：窗口/Surface 物理像素只在输入桥转换，
  捕获 scale、transform/orientation revision 与 Surface generation 可区分重投影和拒绝；
  SDL 窗口跨显示器时同步更新 renderer、backing metrics、运行时状态与 probe 回执。
- `cuic prepare harmony --provider <pack-dir>` 可把经过 framework version/commit、native/input
  ABI、投影协议与 arm64-v8a 校验的 provider SDK 包（原生库、linkage、头文件、许可证），
  与应用投影、host 模板和资源一起材料化为防漂移生成树。产品身份、权限、签名、HAP
  组装与真机证明仍由消费者拥有。

## 0.17.0 (2026-08-30)

### 运行时与公开 API

- 新增 `SemanticRuntime`：库存 `ControlSemantics` 可在 `DesktopApp` 正常帧中自动形成有界、
  带窗口身份和 revision 的语义树；公开 snapshot/diff 与 Activate/Focus/Increment/Decrement/
  Dismiss 类型化动作。Voice/Agent 来源默认拒绝，密码值脱敏，且不包含坐标、按键、IPC、
  进程附加、socket 或命令执行入口。
- 新增 `DesktopApplication`、`WindowId` 与 `SdlEventEnvelope`：一个进程级
  SDL event pump 可管理多个独立窗口，并按窗口隔离焦点、浮层、指针捕获和 Scene3D 登记；
  进程级手柄事件只分配给活动窗口。内部 registry 不公开，托管窗口已拥有独立 semantic
  snapshot/diff/action 路由。
  高级 FrameGraph/effect/transition 同等能力仍待后续闭合。
- `Scene3DView` 新增显式 `PreferSharedFrame` 合成模式与 exactly-once lease 合同。当前 SDL
  生产路径可把有界 SDR CPU RGBA8 帧上传到同一 renderer device，并在普通组件树位置遵守
  sibling z-order、祖先 clip 与圆角；原生 private texture/fence、零拷贝和实机 HDR 未声称完成。

### 渲染内部与验证边界

- 阶段感知保留账本记录 build/measure/layout/paint/semantics/hit-test 的精确状态依赖，支持
  事务式提交/回滚与有界 damage；完整指纹一致的 keyed `Label` 可复用已提交测量输出，shape
  裁剪、无自定义 painter 且使用框架可解析材质的 `Surface` 可按实际阴影偏移提供 paint 证明；
  自定义材质 provider 保守升级为完整 damage。FrameGraph 按完整拓扑
  身份复用调度，同时保留逐帧验证、culling 与执行回执；其余普通 Widget 回调仍保守执行。
- SDL provider 统一 staging/preserve 与 binding snapshot cache，但最终仍执行整窗
  `SDL_RenderPresent`，本版本不声称平台 swapchain 已支持 partial present。
- 受保护的图形验证面新增 v2 AOT pipeline pack、能力 generation/ABI/预算校验、将内容意图、
  surface capability 与 provider HDR/EDR 激活回执分离的色彩管线，以及与独立 CPU oracle
  对比的 compute-vector 候选。它们没有从 `chui` 伞包公开，也不代表 GPU provider、实机
  HDR 或 compute 执行已交付。

- `Widget.probe(...)` 的三个无语义 provider 重载现在显式构造
  `None<ProbeSemanticProvider>`，避免消费者同时导入 SDL 等带 `None` 构造器的枚举时，
  clean 或增量依赖构建出现名称解析歧义；CI 新增外部消费碰撞夹具覆盖两种构建路径。
- 新增 provider-neutral 二维 renderer-effect 契约：`BackdropEffectRequest`、能力快照、帧 generation、
  预算与结构化 receipt；首个 `sdl-readback` adapter 在当前帧内有界采样背景并提供第一版柔化/折射，
  超预算、旧帧、无 provider、失败和降低透明度均保留 Liquid Glass 的确定性 fallback。当前原生像素
  证明限于 macOS SDL，shape union 与其他 GPU backend 未声称完成。
- 新增 `KeyedLayoutTransition`：以稳定业务 key 保留上一帧可见矩形，在重排和响应式网格换列时连续补间
  x/y/width/height；父布局、焦点与命中始终采用目标结构，中途重定向从当前可见位置继续。同步提供
  `LayoutTransitionClip`、`LayoutTransitionGeometry`、减少动态效果回归和可由 CUIC 回放的示例。
- `TextArea` 公开 `TextAreaWrapMode.NoWrap`、可绑定横向偏移、横向滚轮/Shift+滚轮和可拖动底部滑块；普通/装饰文本、选区、光标、IME 与命中测试共享同一横向坐标。最宽逻辑行按文档修订与字体度量缓存，editor 示例加入共享纵向滚动的行号 gutter。
- CUIC kMode/probe 启动器识别 CJPM 对空包目录发出的完整普通警告，同时继续拒绝任意
  应用 stdout、截断警告和近似伪装文本，保持帧协议为唯一响应权威。
- macOS SDL 窗口首次关闭现在核对创建时的原生线程；错线程调用在进入任何原生
  销毁前明确失败，已完成关闭继续幂等。`DesktopApp.run` 也不再让清理期错误
  覆盖更早的帧循环异常。
- `Widget.zIndex(Int64)` 为 `ZStack` 提供稳定的绘制与命中顺序：高值后绘制/先命中，
  同值保持声明顺序，不改变布局、焦点遍历与 `Frame` 广播。
- `cuic shell` 新增一次性 debug UI 回放与结构化 `snapshot/diff`；只启动自身构建的
  debug 子进程，事件白名单完成即退出，不连接现有 PID、不开放 listener/pipe/stdin 控制流，
  release cuic 拒绝入口且 release 应用剔除 opt-in/结果协议标记。
- `WindowSpec.cornerRadius` 为透明自绘窗口提供 SDL 原生 window shape，按缩放转换并在
  resize 后重建；系统装饰窗口继续使用平台原生圆角。

## 0.16.1 (2026-08-27)

- 修复 `HStack` / `Row` 中自然弹性控件加精确 `.width(...)` 后仍吞掉剩余空间的主轴分配
  问题；`.height(...)` 在 `VStack` 中对称生效，显式 `Flexible` / `.layoutWeight()` 保持原语义。
- `TextArea` 新增 `TextAreaChrome.Field | None`；只读行号、日志分栏等嵌入式表面可去掉
  默认输入框描边而不丢失滚动、选区和文本绘制。
- `ButtonStyle.quiet()` 提供无边框的通用紧凑命令样式；与 `Row + IconButton` 组合即可构建
  图标优先工具条，不新增用途型容器。
- `TreeView` 长标签按行内剩余宽度安全省略，避免窄侧栏中的内容覆盖或假性折叠。

## 0.16.0 (2026-08-27)

### 新增

- 新增 `chui.graphics` 跨后端适配合同：应用按 `Core3D` / `Compute3D` 等能力档位、
  限额与电源偏好协商 adapter，不把 Metal、Vulkan、D3D11/12、OpenGL ES、WebGPU
  或软件后端写入业务模型；选择结果与 surface generation 以结构化 receipt 返回。
- 新增带上限的保留式资源与 render packet：资源和 render-item 使用 slot + generation
  身份，序列化、解包和事务式 fake replay 会拒绝越界、悬空绑定、旧 generation 与
  半提交状态，为后续各平台 provider 保留稳定输入面。
- `Scene3DView` 成为可布局、可聚焦的普通 CangHui 叶节点；指针会转换到视图局部坐标，
  归一化手柄连接、轴与按键事件只路由给当前焦点所有者。
- 可选 `scene3d-bgfx` 提供 macOS 同窗口嵌入与原生依赖传递；HarmonyOS 侧新增带版本的
  XComponent C ABI 和 `HarmonyXComponentScene3DHost`，把 attach / resize / frame /
  detach 接入同一 Scene3D 宿主 SPI。

### 修复与验证

- macOS `cuic prnt` 把捕获子进程约束为一个仓颉调度处理器，并在 SDL 入口核对原生线程
  身份，避免等待捕获子进程时把 SDL event loop 迁移到错误线程。
- 新增源码归属包矩阵：全量门会构建并测试 `bench/`、`examples/`、`packages/` 与
  release fixture 中所有正向 `chui` 消费者；原生 Scene3D 输入缺失会留下明确 gap，
  涉及原生 3D 的改动可把该 gap 提升为硬失败。
- CUIC 安装烟测不再只比较版本号：临时安装后的命令必须识别并构建仓库外的
  `[dependencies].chui` 消费者；共享安装版也可通过同一门禁核验。
- 本地源码安装的 provenance 只按实际复制的 `tools/cuic` 子树判定 `+dirty`，不再让
  框架其他目录中的无关工作树状态污染 CUIC 版本身份。

### 仍未声称

- 图形合同和 render packet 不是所列全部后端的完整驱动实现。当前真实像素证明仍集中在
  macOS arm64 Metal；Windows、Linux、Android 与 HarmonyOS provider 像素、实体手柄映射、
  发布者签名、商店发布、生产与 LTS 仍需各自回执。
- HarmonyOS 公共入口不包含 ArkTS/HAP 产品宿主，macOS 同机原生包也不是跨平台
  预编译二进制 SDK。应用的模型、材质、拾取、导航与输入策略继续由消费者拥有。

## 0.15.0 (2026-08-25)

### 新增

- 新增 ArkTS 风格 `Row` 通用水平容器与 `Widget.layoutWeight`：`space`、
  `justifyContent`、`alignItems` 和弹性子项直接复用既有 Stack 引擎；三段信息行通过普通
  padding、最小高度与中间子项权重组合，不再发布目的过窄的专用控件。
- 新增 `canghui-agent-ui` 公开 skill，把框架消费边界、三槽对齐、按钮本征高度、稳定图标、
  窄侧栏换行与亮/暗主题评审变成可直接复用的 Agent 工作流。
- 新增 SDK 式消费快速入口：应用使用锁定 `commitId`、`cjpm.lock` 与 CJPM 用户缓存直接
  `import chui.*`，无需在应用旁保留或修改完整 CangHui checkout。

### 修复与集成

- `Button` 与 `IconButton` 默认不再继承高 `HStack` 的纵向拉伸，避免普通按钮被协同生成代码
  意外撑成整行色块；显式 `.height(...)`/`.fillHeight()` 仍可有意覆盖。
- 基于 CorePlayer、ExplorerX 与 PiHub(CHUI) 的只读消费者审计，吸收了稳定三槽信息行、
  本征控制高度、窄侧栏 FlowRow、块级文本节奏和单状态主题等通用方法；播放、文件传输、
  Pi/DSH、产品导航与平台桥仍由消费者拥有，框架未复制其业务代码。
- 原 `docs/api`、`docs/guide` 与主题文档统一迁入 `manual/`，并彻底移除旧 `docs/` 入口。
  内部工程治理账本不再作为公开能力/组件矩阵随框架分发；公开审计会阻止旧目录和治理矩阵
  重新进入分发面。
- cuic 提升到 `0.6.0`。手册明确 `doctor → pview/probe ascii → prnt → 平台截图` 的
  分层证据顺序，并保留发布构建拒绝 probe/pview 特权执行的安全门。
- cuic 构建现在以消费者 manifest/lock 对应的 CangHui 根为准，并把隔离缓存中的 SDL3 同时加入
  编译期 `LIBRARY_PATH` 与运行期动态库路径；Git 源码依赖不再被 cuic 自身的开发 checkout
  遮蔽，也不要求把原生库写回 CJPM 源码缓存。Doctor 使用同一暂存根，并在缓存尚未生成时检查
  可自动供给它的 Homebrew provider，不再把可构建的全新消费者误报为硬阻塞。

### 仍未声称

- 当前“SDK 式”路径是受锁定和缓存管理的 Git 源码依赖，不是跨目标预编译二进制 SDK。
  后续二进制包仍需固定 Cangjie ABI/工具链、目标模块、native 运行时闭包、校验值、许可和发布者证据。
- 三个消费者只提供需求与方法证据；其产品视觉、平台宿主、设备行为和发布状态不随本版本成为
  CangHui 框架证明。

## 0.14.0 (2026-08-24)

### 安全与发布

- kMode 改为编译调试态专属能力：发布应用会忽略旧环境变量与 argv opt-in，
  `KModePolicy(enabled: true)` 在发布态强制失效，channel override 与 stdio host
  同样 fail closed。
- cuic `0.5.0` 将 `kmode` / `probe` 执行、`pview`、`debug` 与设备捕获收进
  `-g` 构建门；发布 cuic 只保留 `kmode diff` / `probe diff` 静态检查。
- 新增源码网络/控制面审计与发布/调试 fixture 双态回放，防止用单一绿测推断
  release 没有特权入口。
- 新增 macOS candidate/publisher 审计和可选 Developer ID + Hardened Runtime +
  安全时间戳 + Keychain-profile 公证流程；危险 entitlement、开发机绝对路径、
  过大应用符号表、不安全依赖/rpath 与无效公证票据会被拒绝。
- `cuic package build` receipt 现在明确列出 trim/strip、release security audit 与
  publisher signing/notarization 尚未验证，避免把无签名输入包宣传成上架包。
- Windows 构建不再拼接 `cmd.exe` 命令字符串；`cjpm`、参数和环境通过进程 API
  分离传递，`&|%` 等元字符保持字面量。`doctor --verbose` 会保守遮盖绝对路径、
  凭据 URL、secret/key/token/cookie 形态与本机身份值。

### 文档与方法

- 新增中英文安全/发布来源手册，并把源码网络审计、双态控制面回放与 macOS
  发布者证据链接入仓库全量构建 skill。
- 修正中文公开面的 Scene3D 能力说明为八类 provider-neutral 语义投影；
  CangHui Multiplatform / `chui` 是主推广身份，消费者只作为独立验收证据。

### 仍未声称

- 代码签名不能让第三方 fork 无法反编译或二次修改；它让真实发布者产物的替换与
  注入可识别。App Store Connect 提交、审核、实际发布、生产与 LTS 仍需外部回执。

## 0.13.0 (2026-08-24)

### 新增

- `chui.scene3d` 在既有 `Floor`、`Route`、`Vehicle` 与 `UserMarker` 基础上新增
  `Structure`、`Track`、`Facility` 与 `ExitMarker`，并让封闭帧快照可携带通用实体
  尺寸、旋转和 provider-neutral `Scene3DCameraSnapshot`；旧构造保持默认兼容。
- 可选 `packages/scene3d-bgfx` provider 为八种语义类型维护独立资源，并在提交时
  消费帧相机和实体 SRT 变换。

### 修复与集成

- Scene3D Metal 原生门禁加入非默认相机、缩放与旋转实帧，避免只以核心单测推断
  可选驱动已经消费公开字段。
- 公开 manual 与全量构建 skill 修正 PineEase 0.2.0 证据边界：旧证据不证明会话同步、
  产品级视觉或商店上架就绪；产品级 3D 仍需消费者当前会话、制品启动与视觉复核。

### 仍未声称

- 语义调试几何不是产品网格、数字孪生、材质/模型导入、拾取或嵌入式 Scene3D
  视图；其他宿主运行时、发布者签名、公证、商店发布、生产与 LTS 仍需独立证明。

## 0.12.0 (2026-08-24)

### 新增

- `chui.scene3d` 新增带稳定实体类型的 provider-neutral 封闭快照：`Floor`、
  `Route`、`Vehicle` 与 `UserMarker` 可投影为 slab、ribbon、box 与 marker
  四类有界调试几何，同时保留实体身份、位置与可见性。
- 可选 `packages/scene3d-bgfx` provider 增加语义顶点资源、Metal 实帧捕获与
  外部原生归档供应门禁；普通 `chui` 构建不会下载或链接 bgfx 原生库。

### 修复与集成

- macOS SDL/Metal 预览宿主会消费 quit event 并公开只读 `shouldClose()`，使正常
  预览可在关闭请求后 detach；确定性截图模式仍保持有界退出。
- `cuic package build macos` 把生成 receipt 放在
  `Contents/Resources/canghui-packaging-receipt.json`，避免 `.app` 根目录的未封装内容
  破坏严格代码签名校验；Windows/Linux receipt 路径不变。
- PineEase 0.2.0 作为外部消费者证明了产品语义映射、Canvas 2.5D fallback、
  macOS arm64 Metal 伴随预览、SDL 退出/detach 与同宿主上架候选包。消费者证明不
  扩大框架自身的跨平台或产品模型声明。
- 全量构建 skill 新增条件式 Scene3D 原生门禁，明确区分通用 provider 捕获与产品
  消费者证明。

### 仍未声称

- 语义调试几何不是产品网格、数字孪生、材质/模型导入、拾取或嵌入式 Scene3D
  视图；其他宿主运行时、发布者签名、公证、商店发布、生产与 LTS 仍需独立证明。

## 0.11.0 (2026-08-23)

### 新增

- 正式统一 **CangHui（仓绘）**、**CangHui Multiplatform** 与根包 `chui`；
  `cui.probe.v0`、`CUI_*`、`cuic`、`--cui-path` 等既有兼容标识保持不变。
- 新增类型化应用身份、普通/安全设置 provider、应用菜单、状态项、通知权限与
  deep-link 路由契约。
- 新增 macOS 无签名 `.app` 生成，以及 Windows/Linux 的确定性打包输入树与 receipt；
  签名、安装、商店发布和跨宿主运行仍是独立门禁。
- 新增 iOS、Android、HarmonyOS 的平台中立 host/package receipt 与移动生命周期、
  安全区、触摸、文件选择、存储、主题、通知和后台任务契约；这些 receipt 不代表
  完整产品宿主已经随框架交付。
- 新增装饰性 `Surface`、单动作所有者 `InteractionSurface`、组件级样式/语义与
  嵌套交互所有者的确定性诊断。
- 新增容器排版环境；`Label`、`RichText` 与 `RichSpan` 可逐字段继承字族、字号、
  粗体、斜体、下划线和删除线，并允许显式清除继承样式。
- `TextField` 增加 placeholder 契约；`RichText` 增加对齐与行距能力。

### 修复与集成

- 应用打包会递归拒绝已声明资源树中的符号链接，避免嵌套链接把工程外文件带入产物。
- 公开 manual、参考链接、版本镜像与仓库内构建 skill 纳入同一审计门禁；SDL 测试在
  release CI 中不再被降级为非阻断警告。
- `.bold()` 使用真实字体变体解析；找不到真实粗体时才保留兼容回退。容器字体设置会
  同时影响测量、布局、绘制、输入几何与延迟浮层。

### 仍未声称

- 本版本不声称 HarmonyOS 产品宿主、任意路径 Surface、Liquid Glass、平台 blur、
  原生无障碍适配、签名/商店发布或 Windows/Linux 真实宿主运行已经完成。

## 0.10.0 (2026-08-15)

### 新增

- **cuic `pview`**：把当前 CangHui 布局输出为确定性 ASCII 图（`probe ascii` 保留为别名）。
- **cuic `prnt --device/--app`**：设备界面获取命令面；当前为系统截屏 fallback，
  渲染面穿透通道待 Harmony 侧实现。
- **cuic `debug`**：显式调试渠道命令面（生产构建保持默认）。
- **cuic `device list [--json]`**：列出 hdc 设备。
- **`WindowSpec(frameless: true)`**：桌面无边框窗口（等价 `decorated: false`）。
- **`ExternalFramePlane`**：平台无关外部帧平面接口。
- **`PointerInputBridge` / `BoundedMailbox<T>`**：线程安全输入桥与有界队列。

### 变更

- 版本线 `0.9.2 -> 0.10.0`。
- 桌面 `cuic prnt` 不再依赖 `cjpm run` 参数转发（使用 `DesktopCaptureRequest`）。

### 修复 / 内部

- sdl 归属记录（`UPSTREAM`/`LICENSE`/`NOTICE`）与 Windows DLL SHA-256。
- 已闭环特性合入 main（真实桌面捕获、无头 ASCII、设备截图、调试命令面等）。

### 待办（公开）

- Harmony 渲染面穿透 capture service。
- Harmony onTouch -> PointerInputBridge 薄适配（OHOS 构建验证）。
- CangHui CI 门禁。

## Unreleased scroll appearance

- Add shared scrollbar visibility/layout, alpha/color, width/margin/rounding and optional interaction transitions, with matching input geometry across existing scroll surfaces.
- Add Widget.scrollable wrapping the existing ScrollView and post-layout ScrollMetrics; preserve wheel animation and reduced-motion behavior. Clamp short-viewport thumbs and reject non-finite wheel/style inputs.
- Add the scroll-style example and public usage guide; no platform or installed SDK acceptance is implied.

- Expose TextArea.metrics for actual editor gutters; keep metrics as completed-layout snapshots and reuse resolved wrapping instead of repeating default measurements.
