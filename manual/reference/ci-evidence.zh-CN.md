# CI 证据与分道

[English](ci-evidence.md) | **中文**

CangHui 的 CI 不接受"日志是绿的"这种结论。每条道结束都写一份机器可读回执，记录这次运行
到底有什么，后来者可据此复跑或反驳。

## 两条道

| 道 | 入口 | 运行位置 | 证明什么 |
| --- | --- | --- | --- |
| 快速审计 | `scripts/ci-audit.sh` | hosted `audit` 作业（ubuntu-latest）与本地 | 公开面、版本镜像与通道、远端变更守卫、原生来源、许可清点、消费方绑定、发布门谓词、文件行数上限 |
| 构建与测试 | `scripts/ci.sh` | hosted `build-test` 作业（macos-14，受信）与本地 | 审计道的全部，加上仓颉构建/测试、外部消费者编译、包矩阵、GuardKit debug 测试、CLI/安装 smoke、发布排除构建 |

`scripts/test-ci-parity.py` 在"某个快速检查只存在于一条道"时直接失败。需要仓颉工具链、已构建
产物或打包工具的检查在该脚本里逐条登记为 local-only 并写理由，让差异是显式的而不是偶然的。

## 回执契约

`scripts/ci-receipt.py` 写 `target/ci-receipt.json`（审计道写 `target/audit-receipt.json`）：

| 字段 | 含义 |
| --- | --- |
| `schema` | `canghui.ci-receipt.v0` |
| `generatedAt` | 回执生成的 UTC 时间 |
| `result` | `pass`（全部步骤 exit 0 且无失败套件）/ `fail` / `unknown-no-steps` |
| `host` | 操作系统、内核、架构、Python 版本 |
| `git` | commit、分支、dirty 标记与最多 20 个脏路径 |
| `toolchain` | `cjc`、`cjpm`、`CANGJIE_HOME` 与固定 SDL 运行时的版本/revision |
| `steps` | 每步名称、退出码、耗时 |
| `tests` | 从 `cjpm test` 日志解析的每套 `TOTAL` / `PASSED` / `FAILED` |
| `artifacts` | 有界构建产物的路径、大小、SHA-256 |
| `skipped` | 未运行的步骤或道，逐条给理由 |
| `notes` | 道的自由说明 |

测试日志缺失时，回执写 `note: "log missing; totals not recorded"`，而不是默认该套件通过。
运行失败根本不写 pass 回执：`ci.sh` 打印失败步骤并以非零退出。

```bash
bash scripts/ci-audit.sh                      # 快速道，写 target/audit-receipt.json
bash scripts/ci.sh                            # 完整道，写 target/ci-receipt.json
python3 scripts/ci-receipt.py --print         # 查看当前回执
```

## 硬门

- **禁止远端变更**：`scripts/verify-ci-remote-mutation.sh` 对 push、tag、merge、`gh release`、
  `gh pr merge`、`npm publish`、公证、签名、写权限、`pull_request` + `secrets` 判失败；
  自测回放 7 个违规夹具 + 1 个干净场景。
- **禁止静默跳过**：受信道缺 `CANGJIE_HOME` 时报 `::error title=material-missing::` 并失败，
  不再"打印 skipped 仍退出 0"。
- **PR fork-safe**：fork PR 只跑审计道，构建道按策略跳过（无 secrets、不审代码）；
  跳过原因写在 workflow 与审计回执的 `skipped` 里。
- **无回执即失败**：两个 hosted 作业都以 `if-no-files-found: error` 上传回执，
  绿作业没有证据就是红的。

## 回执不主张什么

- 本周期没有执行 hosted 两条道；本地回执只证明本地运行。
- 回执记录的是某台主机的一次测量，不构成对未运行平台的支持声明。
- 检查通过从不授权发布：tag、签名、发布与远端变更仍属 owner 专属操作。
