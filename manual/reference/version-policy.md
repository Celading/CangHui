# Version Policy

**English** | [中文](version-policy.zh-CN.md)

CangHui publishes four independently versioned surfaces, and they are not interchangeable:

| Surface | Where it is declared | Current |
| --- | --- | --- |
| `chui` framework | `cjpm.toml` | `0.18.0` |
| `cuic` command | `tools/cuic/cjpm.toml` | `0.7.0` |
| SDL wrapper package | `sdl/cjpm.toml` | `0.2.0` |
| Optional kits (Symbol / Style / Scene3D) | `packages/*/cjpm.toml` | `0.1.0` |

Applications pin `chui` by `commitId` and freeze it with `cjpm.lock`; the `cuic` they
install and the framework they build against are two separate pins and may differ.

## Compatibility lines

| Line | Meaning | What may change |
| --- | --- | --- |
| `0.18.x` | current compatible line | compatible fixes, documentation, CI and packaging corrections |
| `0.19.0-alpha.N` | next additive train | new public capability; APIs and ABIs may still change between alphas |
| `0.19.0-rc.N` | release candidate for that train | accepted-defect fixes only; public API is frozen |
| `0.19.0` | the additive train, released | nothing that was not already in the last release candidate |
| `1.0.0` | long-lived line | only after the platform, provenance, security, rollback and support-window gates close |

Within `0.18.x` a patch release may not add a public API, rename a public symbol, change a
default that applications already rely on, or bump a native dependency version. Those are
minor-line events even when the code diff is small.

## What decides the number

- **Patch**: a compatible fix for existing documented behaviour.
- **Minor**: an additive public capability set. New APIs land here, not in a patch.
- **Breaking public contract**: an explicit compatibility decision and a new line. A
  breaking change is never shipped as a patch, and never enters the changelog for the
  first time in the release that breaks it.
- A green build, a passing test count or elapsed calendar time does not decide a version.
  The contents of the change decide it.

## Pre-release rules

- `alpha` means "do not pin it in a product unless you accept churn". API and behaviour
  may change between alphas; each alpha gets its own changelog entry.
- `rc` means "API frozen, only fixes". An rc that needs an API change becomes the next
  alpha instead.
- Both alpha and rc still have to pass the same version-mirror audit and native-provenance
  check as a final release. A pre-release tag is not permission to skip a gate.

## Version mirrors

A version is only correct when every mirror agrees. The public audit checks all of them:

- `cjpm.toml` — framework version
- `README.md` and `README.zh-CN.md` — version badges
- `manual/index.md` — documented current line
- `manual/CHANGELOG.md` — current changelog heading
- `tools/cuic/cjpm.toml` — CLI version
- `tools/cuic/src/main.cj` — CLI runtime version
- `tools/cuic/src/harmony_provider_pack.cj` — provider framework version
- `platform/harmony/provider/canghui-harmony-provider-contract.env` — provider contract
- `src/symbol/symbol.cj` — built-in symbol provider version

```bash
python3 manual/skills/canghui-full-build/scripts/audit_public_surface.py
python3 scripts/test-version-mirrors.py
```

A version bump that touches `cjpm.toml` without the matching mirrors fails the audit; the
fix is to update every mirror in the same change, never to relax the audit.

## Dependency and native supply

- Consumers pin `chui` by `commitId`; the framework does not publish a moving branch as a
  supported dependency.
- The Windows SDL runtime is hash-pinned and recorded in [sdl/UPSTREAM.md](../../sdl/UPSTREAM.md).
  The current pin is SDL3 3.4.12 with SDL3_ttf as a reference line identified by hash.
- The macOS runtime comes from the host package manager and is not committed. Its version
  must be recorded before any release claim; if the host supplies a different version, that
  is a dependency event: re-run `python3 scripts/verify-sdl-provenance.py --local`, update
  the recorded table, and land it as its own change.
- A native library change needs its own evidence (version, source revision, hash, license,
  rebuild or non-rebuild statement) even when no public API changed.

## Release discipline

- Maintainers create tags, releases and signed artifacts. A merged pull request is not a
  release, and an automated pipeline never pushes, tags, signs or publishes on its own.
- A version bump is prepared as a reviewable diff, kept separate from feature work, and
  lands together with its documentation and changelog entry.
- Platform availability is stated per platform from measured evidence. A code path, a
  simulator run or a skipped CI job is reported as unsupported, not as support.

## Not promised yet

- No LTS window, patch window or maintenance owner is promised before the `1.0.0` gates
  close.
- No date-based release train: a line ships when its gates are green.
- No format, platform or ABI guarantee is inferred from the presence of code.
