# 发布与 LTS 政策

本页是发布门禁的文本依据：`scripts/release-gate.py` 检查下面的必需分节是否存在，并把仍需
owner 决定的部分保持在 `owner-required` 状态。

## 发布范围

- 框架包 `chui`（当前 `0.18.0`，`static` 输出）、SDL 运行时副本、`cuic` 工具链、源码 SDK
  与各平台原生产物各自独立版本；版本镜面由 `scripts/test-version-mirrors.py` 校验。
- 发布列车与升级条件见 `version-policy.zh-CN.md`：`0.18.x` 维护、`0.19.0-alpha` 预发布、
  `rc` 与 `1.0.0` 门。
- 本页不预设下一次发布号；`1.0.0` 需要 owner 单独批准。

## 支持政策

- 每个已发布 minor 默认支持"当前 minor + 上一个 minor"；`0.18.x` 之外的支持窗口由 owner 决定。
- 支持范围只覆盖有真实平台证据的行；没有设备证据的平台表述为"源码与单测就绪，设备待验"。
- 不承诺未在 `platform-matrix` 门中列出的平台。

## 维护 owner

- 框架维护人：`待 owner 指定`（必须是有权批准发布与回滚的人）。
- 每个发布候选必须写明维护人；GM 与 LTS 分支上的安全修复由同一人负责。

## 补丁窗口

- 安全修复：确认后尽快出补丁版本，目标 7 天内；破坏性修复不进补丁版本。
- 常规缺陷：合并进当前 minor 的下一个补丁版本，窗口由维护人按季度公布。
- 窗口与例外必须在发布回执中记录，不得口头约定。

## 兼容性政策

- 公共 API 遵循 `version-policy.zh-CN.md`：minor 内只增不改；出现破坏性变更必须升 minor 并给出迁移说明。
- 协议串（`canghui.*.v0`）按版本化协议处理：新增字段允许，语义变更需新协议串。
- 原生 ABI（iOS/Harmony surface 桥）以 ABI 版本函数为准，宿主必须在启动时读取。

## 回滚配方

1. 保留上一发布 train 的源码 tag 与产物校验和（`release-gate` 报告与 `ci.sh` 日志一并归档）。
2. 消费者按依赖声明回退到上一版本；路径依赖按 revision 回退，git 依赖按 `commitId` 回退。
3. 原生运行时副本回退后必须重跑 `scripts/bootstrap-macos.sh` 与 `scripts/verify-sdl-provenance.py`，
   确认 install name 与版本标记，再重跑消费方冒烟。
4. 回滚演练结果写入发布回执；没有演练记录的回滚配方不算通过。

## Owner 决定项（未批准前保持阻塞）

- 首次 LTS 版本号与支持年限；
- 维护 owner 姓名与替补；
- 补丁窗口的对外承诺口径；
- `1.0.0` 的兼容性冻结范围。

`scripts/release-gate.py` 在缺少 owner 签核回执（含 `owner-approval: granted` 与 `revision:`）
时返回 `owner-required`，不会把"检查通过"说成"可以发布"。
