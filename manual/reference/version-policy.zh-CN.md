# 版本政策

[English](version-policy.md) | **中文**

CangHui 有四个各自独立版本的部分，不能互相替代：

| 部分 | 声明位置 | 当前 |
| --- | --- | --- |
| `chui` 框架 | `cjpm.toml` | `0.18.0` |
| `cuic` 命令 | `tools/cuic/cjpm.toml` | `0.7.0` |
| SDL 包装包 | `sdl/cjpm.toml` | `0.2.0` |
| 可选 Kit（Symbol / Style / Scene3D） | `packages/*/cjpm.toml` | `0.1.0` |

应用用 `commitId` 固定 `chui`，再由 `cjpm.lock` 锁定；应用安装的 `cuic` 与它实际
构建依赖的框架是两个独立固定点，可以不同。

## 兼容线

| 线 | 含义 | 允许的变更 |
| --- | --- | --- |
| `0.18.x` | 当前兼容线 | 兼容修复、文档、CI 与打包修正 |
| `0.19.0-alpha.N` | 下一条增量线 | 新增公开能力；alpha 之间仍可能改 API/ABI |
| `0.19.0-rc.N` | 该线候选版 | 只修已接受的缺陷；公开 API 冻结 |
| `0.19.0` | 增量线正式发布 | 不超出最后一个候选版已包含的内容 |
| `1.0.0` | 长期线 | 仅在平台矩阵、来源证明、安全、回滚与支持窗口门全部关闭后 |

在 `0.18.x` 内，补丁版不得新增公开 API、重命名公开符号、修改应用已依赖的默认值，
也不得升级原生依赖版本。这些都算增量线事件，哪怕代码改动很小。

## 什么决定版本号

- **补丁**：对既有已记录行为的兼容修复。
- **次版本**：新增的公开能力集合。新 API 落在这里，不落在补丁里。
- **破坏性公开契约**：需要显式的兼容性决定与新的兼容线。破坏性变更永远不按补丁发布，
  也不能等到破坏发生的那一版才第一次出现在 changelog。
- 构建通过、测试条数或日历时间都不决定版本；决定版本的是变更内容。

## 预发布规则

- `alpha` 表示“产品不要固定它，除非接受变动”。alpha 之间可以改 API 与行为，
  每个 alpha 都有独立 changelog 条目。
- `rc` 表示“API 冻结，只修缺陷”。需要改 API 的 rc 直接变成下一个 alpha。
- alpha 与 rc 同样要通过版本镜像审计与原生来源校验；预发布标签不是跳过门禁的许可。

## 版本镜像

只有所有镜像一致，版本才算正确。公开审计会逐项检查：

- `cjpm.toml` — 框架版本
- `README.md` 与 `README.zh-CN.md` — 版本徽章
- `manual/index.md` — 文档登记的当前线
- `manual/CHANGELOG.md` — 当前 changelog 标题
- `tools/cuic/cjpm.toml` — CLI 版本
- `tools/cuic/src/main.cj` — CLI 运行时版本
- `tools/cuic/src/harmony_provider_pack.cj` — provider 框架版本
- `platform/harmony/provider/canghui-harmony-provider-contract.env` — provider 契约
- `src/symbol/symbol.cj` — 内置 Symbol provider 版本

```bash
python3 manual/skills/canghui-full-build/scripts/audit_public_surface.py
python3 scripts/test-version-mirrors.py
```

只改 `cjpm.toml` 而漏掉镜像会让审计失败；正确做法是在同一变更里补齐所有镜像，
而不是放宽审计。

## 依赖与原生供给

- 消费方用 `commitId` 固定 `chui`；框架不把移动分支当作受支持依赖。
- Windows 的 SDL 运行时按哈希固定，记录在 [sdl/UPSTREAM.md](../../sdl/UPSTREAM.md)；
  当前固定 SDL3 3.4.12，SDL3_ttf 只作参考线、按哈希识别。
- macOS 运行时来自宿主包管理器，不入库。任何发布声明前都要记录其版本；宿主提供的
  版本变化属于依赖事件：重跑 `python3 scripts/verify-sdl-provenance.py --local`、
  更新记录表，并作为独立变更落地。
- 原生库变更即使没有公开 API 改动，也需要自己的证据（版本、源 revision、哈希、许可、
  可复现或不可复现构建的说明）。

## 发布纪律

- 打标签、创建发布、签名制品由维护者执行；合并的 PR 不是发布，自动流水线不会自行
  push、打 tag、签名或发布。
- 版本上调以可评审的 diff 提交，与功能改动分开，并与文档、changelog 条目同批落地。
- 平台可用性按实测证据逐平台陈述；代码路径、模拟器结果或跳过的 CI 任务按“不支持”
  记录，不算支持。

## 暂不承诺

- `1.0.0` 门禁关闭前，不承诺 LTS、补丁窗口或维护责任人。
- 没有按日期发车的发布列车：门禁绿了才发。
- 不因代码存在就推断格式、平台或 ABI 保证。
