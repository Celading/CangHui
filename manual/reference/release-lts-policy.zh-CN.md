# 发布与 LTS 政策

本页是发布门禁的文本依据：`scripts/release-gate.py` 检查下面的必需分节是否存在，并把仍需
owner 决定的部分保持在 `owner-required` 状态。

## 发布范围

- 框架包 `chui`（当前 `26.0.0`，SDK 26 preview 线；发布件分 `static` / `nightly` 两通道）、
  SDL 运行时副本、`cuic` 工具链、源码 SDK 与各平台原生产物各自独立版本；
  版本镜面由 `scripts/test-version-mirrors.py` 校验，通道声明由
  `scripts/version-channel.py --check` 校验。
- 发布列车与升级条件见 `version-policy.zh-CN.md`：`26.0.0-preview` 为当前预发布线，
  `26.0.0` 稳定版冻结 public/v0 协议/原生 ABI，`26.x` 只做兼容修复；合成版本形如
  `26.0.0-preview.static.261118022222`。
- 本页不预设下一次发布号；进入稳定版需要 owner 单独批准。

### 本次发布的支持范围（2026-11-17 由 owner 决定，2026-11-19 补 iOS 真机）

- 证明支持：`macos`（arm64，本机 CI 端到端 + 单元测试，见 `release-gate` 报告）。
- 证明支持（限定设备）：`ios` —— **仅 iPad Pro 11-inch（`iPad8,3`，iPadOS 26.2）**，
  2026-11-19 在 revision `d408746` 上完成开发签名的 product 样例与 native-surface probe
  安装、启动与交互回放（`attaches=2 resizes=2 detaches=1 generation=2 frames=55`）。
  iPhone 与 iPad mini 同属 compact 类（owner 2026-11-19 判定），两者本轮均无设备结果，
  按"compact 行未验证"处理，不作支持声明。
- 明确排除，不作任何支持声明：`linux`、`windows`、`harmony`、`android`
  （本轮没有对应设备/运行器证据）。
- 排除不等于能力判定：这些平台的源码路径仍在，接入证据后按同一门禁重新纳入。

## 支持政策

- 每个已发布 minor 默认支持"当前 minor + 上一个 minor"；`0.18.x` 之外的支持窗口由 owner 决定。
- 支持范围只覆盖有真实平台证据的行；`ios` 的行只覆盖上述设备与系统版本，
  其它 iOS 设备仍表述为"源码与单测就绪，设备待验"。
- 不承诺未在 `platform-matrix` 门中列出的平台。

## 维护 owner

- 框架维护人：`Cinyu`（workspace owner，2026-11-17 决定）；替补维护人：`待指定`。
- 每个发布候选必须写明维护人；GM 与 LTS 分支上的安全修复由同一人负责。

## 补丁窗口

- 安全修复：确认后尽快出补丁版本，目标 7 天内；破坏性修复不进补丁版本。
- 常规缺陷：合并进当前 minor 的下一个补丁版本，按季度集中发布。
- 窗口与例外必须在发布回执中记录，不得口头约定。

（2026-11-17 决定：安全 7 天、常规按季度，两个口径对外一致。）

## 兼容性政策

- 公共 API 遵循 `version-policy.zh-CN.md`：minor 内只增不改；出现破坏性变更必须升 minor 并给出迁移说明。
- 协议串（`canghui.*.v0`）按版本化协议处理：新增字段允许，语义变更需新协议串。
- 原生 ABI（iOS/Harmony surface 桥）以 ABI 版本函数为准，宿主必须在启动时读取。
- **1.0.0 兼容冻结范围（2026-11-17 决定）**：`chui` 包的 public 面、`canghui.*.v0`
  协议串语义、原生 ABI 版本函数三者在 1.0.0 冻结；1.x 只增不改，破坏性变更进 2.0。
  冻结不覆盖 debug-only 的 GuardKit 面与 `tools/cuic` 的命令行细节。

## 回滚配方

1. 保留上一发布 train 的源码 tag 与产物校验和（`release-gate` 报告与 `ci.sh` 日志一并归档）。
2. 消费者按依赖声明回退到上一版本；路径依赖按 revision 回退，git 依赖按 `commitId` 回退。
3. 原生运行时副本回退后必须重跑 `scripts/bootstrap-macos.sh` 与 `scripts/verify-sdl-provenance.py`，
   确认 install name 与版本标记，再重跑消费方冒烟。
4. 回滚演练结果写入发布回执；没有演练记录的回滚配方不算通过。

## Owner 决定项（2026-11-17 已决定）

| 决定 | 结论 |
| --- | --- |
| 首次 LTS 版本号与支持年限 | `1.0.0` 作为首个 LTS 候选；每个 LTS minor 自 GA 起 24 个月安全支持，迁移窗口 12 个月 |
| 维护 owner | `Cinyu`；替补 `待指定` |
| 补丁窗口口径 | 安全 7 天内，常规按季度 |
| `1.0.0` 兼容冻结范围 | `chui` public 面 + `canghui.*.v0` 协议语义 + 原生 ABI 版本函数 |

以上结论记录于 owner 2026-11-17 的会话指令；`0.18.0` 本身不升级为 LTS，LTS 声明只随
`1.0.0` 发布生效。

### 2026-11-18 版本线变更（owner 决定）

owner 于 2026-11-18 把版本线定为 **CangHui SDK 26 preview**，细版本号按时间戳
（如 `261118022222`），发布区分 `static` / `nightly`。因此：

- 上表里的"首次 LTS 版本号"改挂到本线第一个稳定版 **`26.0.0`**；`1.0.0` 不再使用。
  支持年限、维护 owner、补丁窗口与冻结范围四项内容不变。
- `0.18.0` 的历史事实保留（聚合 tag `v0.18.0-aggregate.1/2/3` 在远端），但不再是本地版本线。
- 本轮只改口径：没有发布、没有 tag、没有签名；版本线变更本身不等于 LTS 声明。

`scripts/release-gate.py` 在缺少 owner 签核回执（含 `owner-approval: granted` 与 `revision:`）
时返回 `owner-required`，不会把"检查通过"说成"可以发布"。
