# 上游与供应链记录

## 目的

记录 CangHui 与上游 `SunriseSummer/CangjieGUI` 的关系、选择性收口结论，以及 SDL 原生
依赖的来源边界。本文件是仓库内的归属与取证记录，不进入对外发布叙事；对外以
`README.md`、`README.zh-CN.md`、`NOTICE` 与 `THIRD_PARTY_NOTICES.md` 为准。

## 上游身份

- 上游仓库: <https://github.com/SunriseSummer/CangjieGUI.git>
- 许可: MIT（完整保留文本见 `THIRD_PARTY_NOTICES.md`）
- 本地许可: Apache-2.0（见 `LICENSE`），派生部分继续保留上游 MIT 通知
- 本地基线分支: `feature/thin-application-delivery-20260921`
- 当前基线: `25df413`

## 收口规则

1. 上游只作为**候选来源**，不构成产品定义；不做整仓合并，也不因“上游更新”就换架构。
2. 逐个上游提交给出接受 / 拒绝 / 暂缓，并写明能力映射与理由；编译通过不等于接受。
3. 保留 CangHui 自有契约：场景与组件探针、诊断面、打包链路、跨平台 provider 边界。
4. 依赖变更、仅 README 改动、与本地 vendored `sdl` 不兼容的架构替换默认拒绝。
5. 任何产品仓的 CangHui fork 都不整批回流；按能力拆分，产品专属部分留在 fork。

## 当前分叉状态（2026-11-16 实测）

- 远端 `origin/feature/thin-application-delivery-20260921` = `c080898`
  （聚合 PR #16，附带 tag `v0.18.0-aggregate.1/2/3`）。
- 本地独有 24 个提交，远端独有 4 个提交（`c080898`、`c0b2f3c`、`9687757`、`724f6f2`），
  未对齐。
- 2026-11-12 对上游 15 个提交逐个分级，结论 **0 accepted / 7 rejected / 8 deferred**；
  `cjpm.toml` 依赖改动与 README 组被拒（会破坏 vendored `sdl` 与双语公开契约），
  架构替换一律暂缓。该轮无源码改动。
- 本地尚未上游化的交付（下一轮按主题分别收口）：
  - `e65dd30` Harmony 端到端归属文档与最小消费样本；
  - `98bcd71` `cuic package harmony`（package/sign/verify/install 分阶段）；
  - Harmony staging 链路 `5edb492`…`25df413`（含 XComponent 接线、原生闭包打包、字体探测）。
- `923407b`（开关轨道尺寸/滑块颜色）本地已由 `6820f4e` 回退，不再是待上游项；
  产品定制样式按“通用进框架、专属补 manual”的既有政策处理。

## SDL 供应链

明细（版本、revision、哈希、保留决策、漂移风险）见 `sdl/UPSTREAM.md`。摘要：

- SDL3 `3.4.12` @ `f87239e71`，Zlib；Windows DLL 与 macOS dylib 二进制内均读回
  `SDL-release-3.4.12-0-gf87239e71`。
- SDL3_ttf 参考线 `3.2.2`，二进制内无 release 标记，只能按 SHA-256 识别。
- 4 个 Windows DLL 为 git 跟踪的运行时供给（保留决策 D1=A），哈希有记录；
  构建工具链有痕迹（MinGW-w64 GCC 11.0.1），**没有**留存可复现构建命令。
- macOS dylib 不入库，由 `scripts/bootstrap-macos.sh` 从 Homebrew 准备；Homebrew
  当前 `sdl3` 已高于固定版本，重跑 bootstrap 会造成运行时漂移，属已知风险。
- 本仓库不认证上游二进制完整性，也不覆盖 Linux/Android/iOS/HarmonyOS 的逐项来源。

## 校验

```sh
python3 scripts/verify-sdl-provenance.py --local
```

脚本做三件事：把跟踪的 DLL 与 `sdl/UPSTREAM.md` 的记录表逐项比对（大小、SHA-256）、
读取二进制内的 SDL release 标记并与固定版本比对、报告本机未跟踪库与 Homebrew 版本漂移。
失败即退出码非零；本机未跟踪库只报警告，不当作 supply。

## 边界

- 本文件不构成发布、LTS 或平台支持声明。
- 未经 owner 明确授权，不得 push、打 tag、合并分支、发布包或签名。
- 未在目标平台实测的能力只按“代码路径 / 构建通过”叙述，不写成平台支持。
