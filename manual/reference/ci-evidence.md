# CI Evidence and Lanes

**English** | [中文](ci-evidence.zh-CN.md)

CangHui CI does not accept "the log was green". Every lane ends with a machine-readable
receipt that records what the run actually had, so a later reader can replay or refute it.

## Lanes

| Lane | Entry | Runs where | What it proves |
| --- | --- | --- | --- |
| Fast audit | `scripts/ci-audit.sh` | hosted `audit` job (ubuntu-latest) and locally | public surface, version mirrors and channel, remote-mutation guard, native provenance, licence inventory, consumer binding, consumer-build gate fixtures, release-gate predicates, file-size guard |
| Build and test | `scripts/ci.sh` | hosted `build-test` job (macos-14, trusted) and locally | everything the audit lane runs plus Cangjie build/test, external consumer compile, consumer build, package matrix, GuardKit debug tests, CLI/install smoke, release-exclusion build |

`scripts/test-ci-parity.py` fails the build if a fast check exists in only one lane. Commands
that need a Cangjie toolchain, built binaries or packaging tools are listed there as
local-only with the reason, so the divergence is explicit instead of accidental.

## Consumer build gate

The framework's own suite never sees a downstream project. A facade export disappears, a
package renames, or a public type changes shape, and `cjpm test` stays green until the
consumer's first build breaks. `scripts/verify-consumer-build.py` closes that gap:

- Only a consumer declaring `chui` as a **path** dependency that resolves to this repository
  counts as `live`. A consumer pinned to a git commit is recorded as `pinned` and **never
  counts as a pass**: it builds a frozen copy, so a green result says nothing about this tree.
- The consumer runs **its own documented build entry**. A non-zero exit fails the gate and
  the tail of its own error is kept in the record.
- The configuration lives on the host, not in the member repository:
  `$CANGHUI_CONSUMER_MANIFEST`, or `$CANGKUI_GOVERNANCE_ROOT/docs/CangHui/consumers.toml`.
  With no manifest the step records `skip` and says downstream compilation was **not**
  checked; it never passes silently. `--require-consumer` turns that skip into a failure
  (exit code 3).
- `scripts/test-consumer-build.py` proves the control flow with fixtures: a non-live binding
  is not a pass, a failed build is red, and a broken manifest or a vanished consumer
  directory is a broken input rather than a success.

The gate's red is a real red: removing one `public import` from the facade made a downstream
build report 10 errors and this gate fail with it.

## Acceptance ladder

Alongside the gates there is a machine-refusable packet record format
(`tools/cuic/src/acceptance_ladder.cj`). It exists because one failure shape kept recurring: a
primitive with passing tests whose production entry nobody wired, which looks exactly like
finished work from the outside.

```
protocol=canghui.acceptance.v1 code=<id> claimed=<n> evidenced=<n>
  production-entry-wired=yes|no verdict=complete|incomplete [defects=<n>]
```

Four rules separate "looks complete" from "is complete":

- a rung is claimed with no evidence path;
- **tests are claimed while the production entry is unwired** (the main purpose);
- platform behaviour is recorded with no device receipt;
- settlement is claimed before the receiver receipt exists.

An unknown key or rung fails to parse: a typo that silently produced an empty field would leave
the record claiming a rung it never listed.

The ladder is a judgement library, **not yet a gate wired into CI**. Where a packet's record
lives is a project governance convention the framework does not get to decide on its own.

## Receipt contract

`scripts/ci-receipt.py` writes `target/ci-receipt.json` (audit lane:
`target/audit-receipt.json`):

| Field | Meaning |
| --- | --- |
| `schema` | `canghui.ci-receipt.v0` |
| `generatedAt` | UTC timestamp of the receipt |
| `result` | `pass` (all steps exit 0 and no failed suite), `fail`, or `unknown-no-steps` |
| `host` | OS, kernel release, architecture, Python version |
| `git` | commit, branch, dirty flag and up to 20 dirty paths |
| `toolchain` | `cjc`, `cjpm`, `CANGJIE_HOME` and the pinned SDL runtime version/revision |
| `steps` | every step name with exit code and duration |
| `tests` | per-suite `TOTAL` / `PASSED` / `FAILED` parsed from the `cjpm test` logs |
| `artifacts` | path, size and SHA-256 for the bounded build outputs that exist |
| `skipped` | steps or lanes that did not run, each with a reason |
| `notes` | free-form lane notes |

A receipt with a missing test log records `note: "log missing; totals not recorded"` instead
of pretending the suite passed. A run that fails writes no pass receipt at all: `ci.sh`
prints which step failed and exits non-zero.

```bash
bash scripts/ci-audit.sh                      # fast lane, writes target/audit-receipt.json
bash scripts/ci.sh                            # full lane, writes target/ci-receipt.json
python3 scripts/ci-receipt.py --print         # inspect the current receipt
```

## Hard gates

- **No remote mutation.** `scripts/verify-ci-remote-mutation.sh` fails on push, tag, merge,
  `gh release`, `gh pr merge`, `npm publish`, notarisation, signing, write permissions or
  `pull_request` + `secrets`. The guard tests replay seven violating fixtures and one clean
  one.
- **No silent skip.** The trusted lane fails with `::error title=material-missing::` when
  `CANGJIE_HOME` is absent, instead of printing `skipped` and exiting 0.
- **Fork-safe PR path.** Fork pull requests run only the audit lane; the build/test lane is
  skipped by policy (no secrets, unreviewed code). The skip is stated in the workflow and in
  the audit receipt's `skipped` list.
- **Receipt or failure.** Both hosted jobs upload their receipt with
  `if-no-files-found: error`, so a green job without evidence is red.

## What the receipts do not claim

- The hosted lanes were not executed in this cycle; local receipts prove the local runs only.
- A receipt records what one host measured. It is not a platform-support statement for a
  platform that did not run.
- Passing checks never authorise a release: tags, signing, publishing and remote changes stay
  owner-only operations.
