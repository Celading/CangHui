# Version Policy

**English** | [中文](version-policy.zh-CN.md)

This page is the version and release ADR for CangHui. It records the owner decision of
2026-11-18, the constraint the build toolchain imposes, and what each mirror must say.

## Owner decision (2026-11-18)

- The version line is **CangHui SDK 26 preview**: the framework follows the Cangjie SDK 26
  generation instead of the `0.18.x → 0.19.0 → 1.0.0` ladder in this page's earlier revision.
- The detailed version is **timestamped**, for example `261118022222` (`YYMMDDhhmmss`).
- Releases are split into two channels: **`static`** (frozen handoff build) and
  **`nightly`** (per-build).

## What the toolchain allows (measured, not assumed)

`cjpm` validates `[package].version` as plain `x.y.z`; a semver pre-release string is
rejected before any build starts:

```console
$ cjpm check            # cjpm.toml: version = "26.0.0-preview"
Error: the 'version' field '26.0.0-preview' in 'package' field at ./cjpm.toml is wrong,
       the example is '1.0.0'
```

Therefore:

- `cjpm.toml` and every version mirror carry the bare line version **`26.0.0`**;
- stage (`preview`), channel (`static` / `nightly`) and the timestamp live in
  [`version-channel.toml`](../../version-channel.toml) and in the **composed release
  version**, which is what artifacts, receipts and build logs use.

## Version surfaces

CangHui publishes independently versioned surfaces, and they are not interchangeable:

| Surface | Where it is declared | Current |
| --- | --- | --- |
| `chui` framework | `cjpm.toml` | `26.0.0` |
| release stage / channel / stamp | `version-channel.toml` | line `26`, stage `preview`, channel `static`, stamp empty until a build |
| `cuic` command | `tools/cuic/cjpm.toml` | `0.7.0` |
| SDL wrapper package | `sdl/cjpm.toml` | `0.2.0` |
| Optional kits (Symbol / Style / Scene3D) | `packages/*/cjpm.toml` | `0.1.0` |

Applications pin `chui` by `commitId` and freeze it with `cjpm.lock`; the `cuic` they
install and the framework they build against are two separate pins and may differ.

## Composed release version

```
<line version>-<stage>.<channel>.<YYMMDDhhmmss>

static  →  26.0.0-preview.static.261118022222
nightly →  26.0.0-preview.nightly.261118022222
```

```bash
python3 scripts/version-channel.py --compose                 # declared channel + stamp
python3 scripts/version-channel.py --compose --channel nightly --stamp 261118022222
python3 scripts/version-channel.py --describe 26.0.0-preview.nightly.261118022222
python3 scripts/version-channel.py --check                   # gates the tree
```

| Channel | Meaning | Rules |
| --- | --- | --- |
| `static` | frozen handoff build: what a product pins | built from a clean tree at a recorded revision; the stamp is the freeze time and is reused verbatim on rebuild; no `dirty` marker |
| `nightly` | per-build integration artifact | the stamp is the build start; may be built from a dirty tree and then records `dirty-<shortsha>`; never the basis of a support claim |

Both channels pass the same version-mirror audit, licence audit and native-provenance
check. A channel is not permission to skip a gate.

### Two channel vocabularies

`static`/`nightly` describe the handoff artifact. They are **not** the source-SDK feed channel,
which already exists in `tools/cuic`: the source-SDK index validates a per-entry `channel` of
`stable` or `preview` (`source_sdk_index.cj`) and `cuic source-sdk update --channel` selects it.

| Vocabulary | Values | Declared in | Decides |
| --- | --- | --- | --- |
| artifact channel | `static`, `nightly` | `version-channel.toml` | which build of the same version line a product pins |
| SDK feed channel | `stable`, `preview` | source-SDK index rows, `--channel` | which index candidate `cuic` offers for a target |

The current stage is `preview`, so entries for this line belong to the `preview` feed; a
`static` artifact may sit on the `preview` feed until the line goes stable. Do not rename
either vocabulary to make them look alike — they answer different questions.

## Compatibility lines

| Line | Meaning | What may change |
| --- | --- | --- |
| `26.0.0-preview` | current preview line (this page) | additive public capability; APIs and ABIs may change between preview builds |
| `26.0.0` | first stable of the SDK 26 line | freezes the `chui` public surface, `canghui.*.v0` protocol semantics and the native ABI version functions |
| `26.x` | maintenance of the stable line | compatible fixes, documentation and CI corrections only |
| next major | a new line | needs its own ADR; a breaking contract never rides a patch |

Within a maintenance line a patch may not add a public API, rename a public symbol, change a
default that applications already rely on, or bump a native dependency version. Those are
line events even when the code diff is small.

## What decides the number

- **Patch**: a compatible fix for existing documented behaviour.
- **Minor / line event**: an additive public capability set. New APIs land here, not in a patch.
- **Breaking public contract**: an explicit compatibility decision and a new line, with an ADR
  before the change lands.
- The stage moves from `preview` to stable only when the platform matrix, provenance,
  security, rollback and support-window gates are green for that line.
- A green build, a passing test count or elapsed calendar time does not decide a version.
  The contents of the change decide it. When a change does **not** justify a version move, the
  review records what changed, why it is compatible, which line it belongs to, and what would
  have forced a bump.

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
python3 scripts/test-version-channel.py
```

A version bump that touches `cjpm.toml` without the matching mirrors fails the audit; the fix
is to update every mirror in the same change, never to relax the audit.
`version-channel.py --check` additionally proves the stage/channel/stamp declaration still
composes and that the declared line matches `cjpm.toml`.

## Dependency and native supply

- Consumers pin `chui` by `commitId`; the framework does not publish a moving branch as a
  supported dependency.
- The Windows SDL runtime is hash-pinned and recorded in [sdl/UPSTREAM.md](../../sdl/UPSTREAM.md).
  The current pin is SDL3 3.4.12 with SDL3_ttf as a reference line identified by hash.
- The macOS runtime comes from the host package manager and is not committed. Its version
  must be recorded before any release claim; if the host supplies a different version, that
  is a dependency event: re-run `python3 scripts/verify-sdl-provenance.py --local`, update the
  recorded table, and land it as its own change.
- A native library change needs its own evidence (version, source revision, hash, licence,
  rebuild or non-rebuild statement) even when no public API changed.

## Release discipline

- Maintainers create tags, releases and signed artifacts. A merged pull request is not a
  release, and an automated pipeline never pushes, tags, signs or publishes on its own.
- A version bump is prepared as a reviewable diff, kept separate from feature work, and lands
  together with its documentation and changelog entry.
- Platform availability is stated per platform from measured evidence. A code path, a
  simulator run or a skipped CI job is reported as unsupported, not as support.

## Not promised yet

- No LTS window or patch window is claimed for `26.0.0-preview`; the window the owner decided
  on 2026-11-17 (24 months security support, 12 months migration, security patches within 7
  days, regular patches quarterly) attaches to the first **stable** `26.0.0` of this line,
  replacing the earlier `1.0.0` naming of that milestone.
- No date-based release train: a line ships when its gates are green.
- No format, platform or ABI guarantee is inferred from the presence of code.
