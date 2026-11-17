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

Reconciled `2026-11-12`; every number comes from a file.

| Item | Value | Source |
|---|---|---|
| Framework version | `26.0.0` | `CangHui/cjpm.toml:4` |
| Framework HEAD at reconciliation | `63a04c7` (staging bridge + receipt provenance) | `git -C CangHui rev-parse HEAD` |
| Provider version | `20260924.1` | `canghui-harmony-provider.env` |
| Provider HEAD | `420b9e61fddd0f0e131ef1c32109c35d3d0e9dbd` | `git -C HarmonyHap/CangHUI rev-parse HEAD` |
| Framework commit pinned by provider | `cf484a5b6d5d48d4f603c536ba498acd073a9ad2` | same file |
| Gap | **51 commits behind** (cf484a5 is an ancestor of HEAD) | `git log --oneline cf484a5..HEAD | wc -l` |
| Surface ABI | `canghui.harmony-native-surface/v1` | provider env |
| Input ABI | `canghui.harmony-pointer/v2` | provider env |
| Projection protocol | `canghui.harmony-projection/v1` | provider env |
| Target ABI | `arm64-v8a` | provider env |
| Provider pack digest | `chui-harmony-v1:653:1670360006` | `cuic prepare harmony` receipt |
| Sample projection outputDigest | `chui-harmony-v1:1418:1253034869` | measured 2026-11-09 |

The row that matters most is **43 commits behind**: the projection was not
generated from the current framework HEAD. Capability claims must cite the
provider revision, not framework HEAD.

## Clean-Workspace Command Ladder

The project must declare the framework dependency. `CANGHUI_FRAMEWORK_ROOT` selects the
framework for CLI internals, but it does not resolve `chui` for a project outside the framework
tree, so a copied sample needs an absolute path:

```toml
[dependencies]
chui = { path = "/path/to/CangHui" }
```

```bash
export CANGHUI_FRAMEWORK_ROOT=/path/to/CangHui
export CANGHUI_PROVIDER=/path/to/CangHUI-provider

(cd "$CANGHUI_PROVIDER" && ./scripts/prepare-harmony.sh)
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" doctor harmony
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" prepare harmony . --provider "$CANGHUI_PROVIDER"

# 3. consumer build: cross-compile + package (no DevEco project needed)
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" stage harmony . --out dist/harmony
```

Expected:

```text
Harmony projection ready (canghui.harmony-projection/v1)
Output: <absolute>/<project>/.canghui/generated/harmony
Receipt: {"protocol":"canghui.harmony-projection/v1", ... ,
          "limitations":["accessibility-actions-field-gated","device-ime-field-gated",
                         "signing-and-product-permissions-owned-by-consumer"]}
```

`cuic doctor harmony` on this macOS host (2026-11-09): DevEco Studio, OpenHarmony
SDK, hvigor, hdc, native clang `ready`; device visibility `degraded`; the
framework-repo ArkTS/HAP adapter check `blocked` (the framework ships no HAP host).

Runnable sample: [`manual/samples/harmony-xcomponent-min`](../samples/harmony-xcomponent-min/README.md).

## Staging a HAP Without a DevEco Project

`cuic stage harmony` owns the half `cuic package harmony` does not: it compiles
the product Cangjie sources for `aarch64-linux-ohos`, generates a disposable
hvigor project (ArkTS shell, resources, the prebuilt Cangjie library) and runs
hvigor only for ArkTS compilation and HAP packing.

Prerequisites, all discoverable from files:

| Need | Default / override |
| --- | --- |
| OHOS-capable Cangjie SDK (must expose `build-tools/tools/bin/cjpm` and `api/lib/linux_ohos_aarch64_cjnative`) | required: `CANGHUI_OHOS_CANGJIE_HOME` or `--toolchain` |
| Prepared provider pack (`sdl/.sdl3-ohos` with 4 `.so` files) | required: `CANGHUI_HARMONY_PROVIDER` or `--provider` |
| DevEco hvigor + OpenHarmony sysroot | `/Applications/DevTools/DevEco-Studio.app/Contents`, override `CANGHUI_DEVECO_HOME` or `--deveco` |

The product must declare the function the generated host starts:

```toml
[harmony]
source-roots = ["src"]
target-package = "my_product"
entry-function = "runHarmonyApp"   # public (Int32, Int32, Float32) -> Unit
```

Then:

```bash
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" stage harmony . --out dist/harmony-stage
```

Outputs (`<abi>` comes from the provider pack, currently `arm64-v8a`):

```text
Harmony staging complete (canghui.harmony-stage/v1)
Cangjie library: <out>/cangjie/target/aarch64-linux-ohos/release/<pkg>/lib<pkg>.so
Unsigned HAP:    <out>/<target-package>-<abi>-unsigned.hap
Receipt:         <out>/harmony-stage-receipt.json
```

`--out` defaults to `<project>/dist/harmony`. With `--sign debug|material` the
signed copy is `<out>/<target-package>-<abi>-<mode>.hap` and `shippedArtifact`
points at it; with `--sign none` the unsigned artifact is what ships.

The generated page instantiates the surface for real:

```ts
XComponent({ id: 'canghui-surface', type: XComponentType.SURFACE,
             libraryname: 'canghui_surface_bridge' })
  .onLoad(() => { startApp('960', '640', '1.0') })
```

`libraryname` makes ArkUI load `libcanghui_surface_bridge.so` and hand it the
`OH_NativeXComponent`; the generated bridge registers the surface callbacks and
publishes the window with the provider's exported `CangHUI_OHOS_SurfacePublish`
(`Clear` on destroy, `Attached` readable through the exported `surfaceState()`).
It links `CangHui::NativeSurface` plus `ace_napi.z ace_ndk.z` and carries no
attach ABI of its own. The HAP readback asserts
`libs/<abi>/libcanghui_surface_bridge.so` is present.

Stages recorded in the receipt: `prepare`, `cangjie-cross-compile`,
`arkts-project`, `assembleHap`, `readback`, `app-check`. The receipt also carries
`frameworkCommit`, `providerCommit`, `providerDigest`, `targetAbi`,
`toolVersions`, the Cangjie library and HAP digests, the native-closure decision
list, and the readback/app-check results. The artifact is unsigned by design;
installing it on a commercial HarmonyOS device still requires Huawei-issued
signing material (`cuic package harmony --sign material`). Version note: the
staging lane needs a Cangjie release that supports `@When` on imports; the
1.2.0-beta.rc3 toolchain in `~/.cangjie-sdk/26.0` rejects conditional imports,
so the default is the 1.1.3 HarmonyOS SDK.

## Failure Diagnosis

| Symptom | Cause | Fix |
|---|---|---|
| `Harmony provider framework mismatch: expected 0.17.0, got 0.18.0` | `cuic` on `PATH` is older than the checkout | use `<CangHui>/tools/cuic/bin/cuic` |
| `CangHui dependency is not resolved` | no `[dependencies].chui` and no `CANGHUI_FRAMEWORK_ROOT` | set either |
| `Harmony provider artifact ... must be a regular file` | incomplete or symlinked provider pack | re-run `prepare-harmony.sh` |
| `No hdc target is currently visible` | no authorized device | `hdc list targets` |
| `arm64-v8a` link failure | Cangjie SDK lacks OHOS target modules | use an OHOS-capable SDK |
| `library not found for -lSystem` during staging | host-side dynamic artefacts linked without the macOS SDK | cuic injects `SDKROOT` from `xcrun --show-sdk-path`; export it yourself if `xcrun` is unavailable |
| staging hangs with no output | `cjpm` parallel `--scan-dependency` deadlock on this framework | cuic builds with `-j 1` |
| `build method can have only one root node` | generated page returned `XComponent` directly | page wraps it in `Stack()` |
| `undefined symbol: canghui_harmony_surface_attach` | bridge built against `CangHuiHarmonyXComponentHost.h` instead of the pack's exported ABI | call `CangHUI_OHOS_Surface*` only |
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
| package | HAP assembly and signing | passed on 2026-11-12 (`cuic stage harmony` → unsigned HAP, readback 5/5) |
| device | install + attach/resize/frame/draw + captured frame | passed on 2026-11-12 (signed with an already-authorized Huawei debug profile; replay and frame captured under `aa pre-start` while the screen was locked; no foreground-window pass yet) |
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

## Packaging a HAP without a DevEco project

`cuic package harmony` turns one staged module directory into a HAP, with explicit stages and an
honest verdict per stage:

```bash
cuic package harmony [project] \
  --build <dir> --bundle <bundle.name> --out dist/harmony \
  [--sign none|debug|material] [--material <file>] [--device <id>] [--json]
```

- `--build` must contain `module.json`; `ets/`, `libs/`, `resources/`, `resources.index` and
  `pack.info` are packed when present.
- `--sign none` writes `<short>-all-unsigned.hap` only.
- `--sign debug` uses the OpenHarmony SDK debug material
  (`OpenHarmony.p12`, `OpenHarmonyProfileDebug.pem`, `UnsgnedDebugProfileTemplate.json`) and
  reports `verify-app-success` when the signature verifies.
- `--sign material` reads `keystoreFile`, `keyAlias`, `keyPwd`, `keystorePwd`, `appCertFile`,
  `profileFile` and optional `signAlg` from a caller-owned JSON file.
- `--device` runs `hdc -t <id> install` and records the verdict instead of inventing success.
- The command writes `package-receipt.json` next to the artifacts with the HAP digests, the SDK
  and tool paths, and one verdict per stage (`package`, `sign`, `verify`, `install`).

Every step runs the SDK command-line tools directly (`app_packing_tool.jar`, `hap-sign-tool.jar`,
`hdc`); no hvigor and no DevEco project is required. `CANGHUI_OHOS_SDK` overrides the SDK root, and
`JAVA_HOME` overrides the JVM used for the jars.

Signing trust is a device property, not a packaging property: a HarmonyOS commercial device only
accepts Huawei-issued profiles, so a locally generated OpenHarmony debug profile verifies locally
but fails `hdc install` with `fail to verify pkcs7`. Consumer installs therefore need
DevEco/AGC-issued material; the unsigned and Material stages are unaffected.

### Installing your own build for device replay

The Huawei-issued profiles a developer machine already collected under `~/.ohos/config/`
(`default_<alias>_<hash>.p7b` with the matching `.p12`/`.cer`) each pin a bundle name and a
device-UDID list, so they can sign your build as long as you adopt that bundle name:

1. `hdc shell bm get --udid`, then decode candidate profiles with
   `openssl smime -verify -noverify -inform DER -in <profile>.p7b` and pick one whose
   `bundle-info.bundle-name` you can adopt and whose `debug-info.device-ids` lists the device.
2. Set that bundle name as `[application].identifier` and stage as usual.
3. Sign through hvigor rather than `hap-sign-tool`: the keystore passwords sit in an encrypted
   material cache that `keytool` and `hap-sign-tool` cannot open (`keystore password was
   incorrect`), while hvigor can. Copy the owning project's `signingConfigs` block into the
   staged `build-profile.json5`, point the product's `signingConfig` at it, and re-run
   `assembleHap`; the result is `entry-default-signed.hap`.
4. `hdc -t <device> install -r entry-default-signed.hap`.

Launching still needs an unlocked screen: in developer mode `aa start` answers
`10106102 The device screen is locked during the application launch`, and `power-shell wakeup`
plus `uitest` swipes do not unlock a passcode-protected device. Schedule device replay for a
session in which the screen is unlocked.
