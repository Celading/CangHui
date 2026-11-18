# 版本政策

[English](version-policy.md) | **中文**

本页是 CangHui 的版本与发布 ADR：记录 owner 2026-11-18 的决定、构建工具链的硬约束，
以及每个版本镜像必须写什么。

## owner 决定（2026-11-18）

- 版本线定为 **CangHui SDK 26 preview**：框架对齐仓颉 SDK 26 代际，不再沿用本页旧版的
  `0.18.x → 0.19.0 → 1.0.0` 阶梯。
- 细版本号按**时间戳**，例如 `261118022222`（`YYMMDDhhmmss`）。
- 发布区分两个通道：**`static`**（冻结交付件）与 **`nightly`**（每次构建）。

## 工具链允许什么（实测，不是假设）

`cjpm` 只接受朴素 `x.y.z` 的 `[package].version`，semver 预发布串在构建前就被拒绝：

```console
$ cjpm check            # cjpm.toml: version = "26.0.0-preview"
Error: the 'version' field '26.0.0-preview' in 'package' field at ./cjpm.toml is wrong,
       the example is '1.0.0'
```

因此：

- `cjpm.toml` 与全部版本镜像只写裸版本线 **`26.0.0`**；
- 阶段（`preview`）、通道（`static` / `nightly`）与时间戳放在
  [`version-channel.toml`](../../version-channel.toml) 与**合成发布版本**里，制品、回执与
  构建日志都用合成版本。

## 版本面

| 部分 | 声明位置 | 当前 |
| --- | --- | --- |
| `chui` 框架 | `cjpm.toml` | `26.0.0` |
| 发布阶段/通道/时间戳 | `version-channel.toml` | `line 26`、`stage preview`、`channel static`、`stamp` 留空待构建 |
| `cuic` 命令 | `tools/cuic/cjpm.toml` | `0.7.0` |
| SDL 包装包 | `sdl/cjpm.toml` | `0.2.0` |
| 可选 Kit（Symbol / Style / Scene3D） | `packages/*/cjpm.toml` | `0.1.0` |

应用按 `commitId` 钉住 `chui` 并用 `cjpm.lock` 冻结；它安装的 `cuic` 与它构建所用的框架
是两个独立 pin，可以不同。

## 合成发布版本

```
<版本线>-<阶段>.<通道>.<YYMMDDhhmmss>

static  →  26.0.0-preview.static.261118022222
nightly →  26.0.0-preview.nightly.261118022222
```

```bash
python3 scripts/version-channel.py --compose                 # 用声明的通道与时间戳
python3 scripts/version-channel.py --compose --channel nightly --stamp 261118022222
python3 scripts/version-channel.py --describe 26.0.0-preview.nightly.261118022222
python3 scripts/version-channel.py --check                   # 树的门禁
```

| 通道 | 含义 | 规则 |
| --- | --- | --- |
| `static` | 冻结交付件：产品钉的就是它 | 从干净树在已记录 revision 上构建；时间戳是冻结时刻，重建逐字复用；不得带 `dirty` 标记 |
| `nightly` | 每次构建的集成件 | 时间戳是构建开始时刻；可来自脏树，但须记 `dirty-<shortsha>`；**不得**作为支持声明依据 |

两个通道过同一套版本镜像审计、许可审计与原生来源校验。通道不是跳门禁的许可。

### 两套 channel 词表

`static`/`nightly` 描述的是**交付件**通道；它**不是**源码 SDK 的 feed 通道。后者在
`tools/cuic` 里已经存在：源码 SDK 索引对每条记录校验 `channel` 为 `stable` 或 `preview`
（`source_sdk_index.cj`），由 `cuic source-sdk update --channel` 选择。

| 词表 | 取值 | 声明位置 | 决定什么 |
| --- | --- | --- | --- |
| 交付件通道 | `static`、`nightly` | `version-channel.toml` | 同一版本线里产品钉哪一次构建 |
| SDK feed 通道 | `stable`、`preview` | 源码 SDK 索引记录、`--channel` | `cuic` 为某个 target 提供哪个候选 |

当前阶段是 `preview`，所以本线在源码 SDK 索引里属于 `preview` feed；`static` 交付件在
升稳定前也可以留在 `preview` feed。两套词表不要为了"看起来一致"而合并——它们回答的是
两个不同问题。

## 兼容线

| 线 | 含义 | 允许变化 |
| --- | --- | --- |
| `26.0.0-preview` | 当前预发布线（本页） | 增量公共能力；API/ABI 在预发布构建之间可变 |
| `26.0.0` | SDK 26 首个稳定版 | 冻结 `chui` 公开面、`canghui.*.v0` 协议语义与原生 ABI 版本函数 |
| `26.x` | 稳定线维护 | 仅兼容修复、文档与 CI 修正 |
| 下一个大版本 | 新线 | 需要自己的 ADR；破坏性契约不得搭补丁车 |

维护线里的补丁不得新增公共 API、重命名公共符号、改动应用已依赖的默认值，或抬高原生依赖
版本。这些属于线级事件，即使 diff 很小。

## 什么决定版本号

- **补丁**：修复既有已写文档行为。
- **次版本 / 线级事件**：增量公共能力集。新 API 落这里，不落补丁。
- **破坏性公开契约**：显式兼容决定 + 新线，且先有 ADR。
- 阶段从 `preview` 转稳定，只在该线的平台矩阵、来源、安全、回滚与支持窗口门全部通过后发生。
- 构建绿、测试条数或日历时间都不能决定版本号，决定权在改动内容。若改动不足以升版本，
  review 需记录：改了什么、为何兼容、属于哪条线、以及在什么情况下会被迫升版本。

## 版本镜像

只有全部镜像一致，版本才算正确。公开面审计会逐项检查：

- `cjpm.toml` — 框架版本
- `README.md` 与 `README.zh-CN.md` — 版本徽章
- `manual/index.md` — 文档当前线
- `manual/CHANGELOG.md` — 当前 changelog 标题
- `tools/cuic/cjpm.toml` — CLI 版本
- `tools/cuic/src/main.cj` — CLI 运行时版本
- `tools/cuic/src/harmony_provider_pack.cj` — provider 框架版本
- `platform/harmony/provider/canghui-harmony-provider-contract.env` — provider 契约
- `src/symbol/symbol.cj` — 内置 symbol provider 版本

```bash
python3 manual/skills/canghui-full-build/scripts/audit_public_surface.py
python3 scripts/test-version-mirrors.py
python3 scripts/test-version-channel.py
```

改了 `cjpm.toml` 却漏改镜像会直接审计失败；正确做法是同一次改动里改齐所有镜像，
而不是放宽审计。`version-channel.py --check` 另外证明阶段/通道/时间戳声明仍可合成，
且声明的版本线与 `cjpm.toml` 一致。

## 依赖与原生供给

- 消费方按 `commitId` 钉住 `chui`；框架不把移动分支当作受支持依赖。
- Windows SDL 运行时按哈希固定，记录在 [sdl/UPSTREAM.md](../../sdl/UPSTREAM.md)；
  当前固定 SDL3 3.4.12，SDL3_ttf 为按哈希识别的参考线。
- macOS 运行时来自宿主包管理器，不入库。任何发布声明前必须记录其版本；宿主换版本属依赖事件：
  重跑 `python3 scripts/verify-sdl-provenance.py --local`，更新记录表，并作为独立改动落库。
- 原生库变更即便没动公开 API，也要有自己的证据（版本、源 revision、哈希、许可、
  可重建或不可重建的说明）。

## 发布纪律

- tag、release 与签名制品由维护者创建。PR 合并不是发布，自动流水线不得自行 push/tag/签名/发布。
- 版本升级作为可审 diff 准备，与功能工作分开，并与文档和 changelog 条目同批落地。
- 平台可用性按实测证据逐平台表述。代码路径、模拟器运行或被跳过的 CI 一律记为不支持，
  不得写成支持。

## 尚未承诺

- `26.0.0-preview` 不承诺 LTS 或补丁窗口；owner 2026-11-17 定的窗口（安全支持 24 个月、
  迁移窗口 12 个月、安全补丁 7 天内、常规按季度）挂到本线第一个**稳定版** `26.0.0`，
  取代先前把它称作 `1.0.0` 的口径。
- 没有按日期的发布列车：门禁全绿才发。
- 不因为代码存在就推断格式、平台或 ABI 保证。
