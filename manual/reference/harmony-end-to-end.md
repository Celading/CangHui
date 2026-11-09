# HarmonyOS End to End: Who Draws, Who Receives, Who Proves

**English** | [中文](harmony-end-to-end.zh-CN.md)

This page answers a recurring question: **what does `frame()` actually do**, and
which layer produces a pixel on HarmonyOS. It gives commands, expected output,
failure diagnosis, and proof classes — not a "support level" slogan.

## Conclusion First

- `HarmonyNativeSurfaceBridge.frame()` validates arguments, rejects a retired
  generation, and records `frameId / timestamp / frameCount`. **It does not draw,
  and it should not.**
- Drawing has two paths (section 3). Only the SDL render-loop path has device
  evidence today.
- "`frame()` just increments a counter" is true; "therefore HarmonyOS has no
  rendering outlet" is the mistake — it confuses the ingress with the renderer.

## Ownership

| Layer | Owns | Does not own |
|---|---|---|
| `Cangku/CangHui` (framework) | platform-neutral `chui` / `sdl`, component contracts, `NativeSurfaceRenderer` SPI, XComponent ingress C ABI, ArkTS/IME/Ability templates, `cuic prepare harmony` | ArkTS/HAP product host, identity, permissions, signing, pixel backend |
| `HarmonyHap/CangHUI` (provider) | SDL3 OHOS video backend over `OHNativeWindow`, Vulkan `VK_OHOS_surface` + EGL/GLES fallback, namespace projection (`cangjiegui_harmony.cui`), provider pack and CMake config | framework source (read-only projection), product models, HAP assembly |
| Consumer | product model/views, ArkTS pages and XComponent host, input policy, identity/permissions, HAP assembly and signing, device receipts | framework internals |
| Device | actual pixels, final keyboard/touch/IME behaviour | — |

## Two Paths to a Pixel

### Path A: application loop (device-proven)

```text
ArkTS XComponent(SURFACE)
  └─ onSurfaceCreated(surfaceId)
       └─ consumer native bridge: OH_NativeWindow_CreateNativeWindowFromSurfaceId
            └─ publish SDL global properties (native_window / width / height / scale)
                 └─ chui.DesktopApp.run { view }            ← product code
                      └─ SDL3 OHOS video backend (provider): Vulkan → EGL/GLES fallback
                           └─ pixels into OHNativeWindow (the XComponent surface)
                      └─ every vsync: host.onFrame(ts, target) → ingress.frame(...)  ← facts only
```

`frame()` here is the frame clock plus generation gate. `present` is done by the
SDL render loop.

### Path B: embedded Scene3D (contract frozen, device pending)

```text
HarmonyXComponentScene3DHost.refresh()
  └─ consumes the bridge's new frame / surface revision
       └─ NativeSurfaceRenderer.draw(frame)      ← the rendering outlet, implemented by the product
```

Code: `src/scene3d/harmony_xcomponent_scene3d_host.cj`. The provider capability
matrix marks the generated native renderer as `device-pending`; do not write it
as device-verified.

## Version, ABI, Digest Manifest

Reconciled `2026-11-09`; every number comes from a file.

| Item | Value | Source |
|---|---|---|
| Framework version | `0.18.0` | `CangHui/cjpm.toml:4` |
| Framework HEAD at reconciliation | `afdd1344b1ae1d35e19f37d0d9c209f753ac2c4a` | `git -C CangHui rev-parse HEAD` |
| Provider version | `20260924.1` | `canghui-harmony-provider.env` |
| Provider HEAD | `420b9e61fddd0f0e131ef1c32109c35d3d0e9dbd` | `git -C HarmonyHap/CangHUI rev-parse HEAD` |
| Framework commit pinned by provider | `cf484a5b6d5d48d4f603c536ba498acd073a9ad2` | same file |
| Gap | **40 commits behind** (cf484a5 is an ancestor) | `git merge-base --is-ancestor` |
| Surface ABI | `canghui.harmony-native-surface/v1` | provider env |
| Input ABI | `canghui.harmony-pointer/v2` | provider env |
| Projection protocol | `canghui.harmony-projection/v1` | provider env |
| Target ABI | `arm64-v8a` | provider env |
| Provider pack digest | `chui-harmony-v1:653:1670360006` | `cuic prepare harmony` receipt |
| Sample projection outputDigest | `chui-harmony-v1:1418:1253034869` | measured 2026-11-09 |

The row that matters most is **40 commits behind**: the projection was not
generated from the current framework HEAD. Capability claims must cite the
provider revision, not framework HEAD.

## Clean-Workspace Command Ladder

```bash
export CANGHUI_FRAMEWORK_ROOT=/path/to/CangHui
export CANGHUI_PROVIDER=/path/to/CangHUI-provider

(cd "$CANGHUI_PROVIDER" && ./scripts/prepare-harmony.sh)
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" doctor harmony
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" prepare harmony . --provider "$CANGHUI_PROVIDER"
```

Expected:

```text
Harmony projection ready (canghui.harmony-projection/v1)
Output: .canghui/generated/harmony
Receipt: {"protocol":"canghui.harmony-projection/v1", ... ,
          "limitations":["accessibility-actions-field-gated","device-ime-field-gated",
                         "signing-and-product-permissions-owned-by-consumer"]}
```

`cuic doctor harmony` on this macOS host (2026-11-09): DevEco Studio, OpenHarmony
SDK, hvigor, hdc, native clang `ready`; device visibility `degraded`; the
framework-repo ArkTS/HAP adapter check `blocked` (the framework ships no HAP host).

Runnable sample: [`manual/samples/harmony-xcomponent-min`](../samples/harmony-xcomponent-min/README.md).

## Failure Diagnosis

| Symptom | Cause | Fix |
|---|---|---|
| `Harmony provider framework mismatch: expected 0.17.0, got 0.18.0` | `cuic` on `PATH` is older than the checkout | use `<CangHui>/tools/cuic/bin/cuic` |
| `CangHui dependency is not resolved` | no `[dependencies].chui` and no `CANGHUI_FRAMEWORK_ROOT` | set either |
| `Harmony provider artifact ... must be a regular file` | incomplete or symlinked provider pack | re-run `prepare-harmony.sh` |
| `No hdc target is currently visible` | no authorized device | `hdc list targets` |
| `arm64-v8a` link failure | Cangjie SDK lacks OHOS target modules | use an OHOS-capable SDK |
| no picture after `frame()` | only ingress wired; no `DesktopApp` loop or SDL surface properties | follow Path A |

## Negative Cases

1. Destroy and recreate the surface while looping → new generation; old frames rejected.
2. Replay a retired generation → `HARMONY_BRIDGE_STALE_GENERATION`.
3. Pass zero/oversized scale → `HARMONY_BRIDGE_INVALID_ARGUMENT`.
4. Resize mid-frame → surface revision changes, renderer re-attaches.
5. Block the UI thread for a frame period → no frame accepted for that interval.
6. Unbind the renderer and keep sending frames → frames accepted, no pixels.

## Proof Classes

| Class | Meaning on this path | Status |
|---|---|---|
| source | framework/provider/sample sources and contracts agree | passed |
| build | `cuic prepare harmony` projection succeeds and is idempotent | passed (fixed receipt digest) |
| package | HAP assembly and signing | **not passed** (no HAP project in the framework) |
| device | install + attach/resize/frame/draw + screenshot | **not passed** (no device) |
| release | distribution/store | not started |
| owner-acceptance | product-owner acceptance | not started |

Historical device proofs (provider `proofs/`, **not** proofs of this revision):
`20260823` HiVNC device pixels/theme/input; `20260824` GeekPDA system IME into a
native TextField; `20260902` provider pack contract with device replay explicitly
pending; `20260924` matrix refresh recorded `deviceReplay: pending`.

## Non-Claims

- Not "the framework ships a HarmonyOS release": it ships ingress contracts and templates.
- `frameCount` is not pixel proof; pixels need a screenshot or a native frame capture.
- Historical device receipts are not current-revision proof.
- A successful sample projection is not "runs on HarmonyOS PC".
