# Harmony XComponent Minimal Consumer

A deliberately small consumer that proves the CangHui → Harmony handoff from a
clean checkout: project config, one view, one Harmony entry, one ArkTS page, one
native bridge. It is a **sample**, not a HAP project and not a release claim.

## Device Evidence (2026-11-12)

The sample was built, signed (with an already-authorized Huawei debug profile), installed and
replayed on `LMR-AL00` (API 26): attach/resize/frame/detach plus six negative cases ran through
the framework bridge, and the renderer produced a captured frame
(`1276x2848`, captured from a pre-started ability while the device was locked).
It ran under `aa pre-start` because a locked developer-mode device refuses `aa start`.
The same run surfaced and fixed a real gap: the text backend probed no HarmonyOS
`/system/fonts` path, so every HarmonyOS app died in `Renderer.init`.

## What It Proves

- `cuic prepare harmony` can materialize a consumer projection for this project
  from the framework checkout plus a prepared Harmony provider.
- The generated host templates (`CangHuiHost.ets`, `CangHuiTextInputHost.ets`,
  `CangHuiAbilityHost.ets`, `module.json5.fragment`) are the whole ArkTS-side
  contract: surface generations, pointer/key mailboxes, IME session, ability
  lifecycle.
- The native bridge receives a surface and publishes it to the provider's SDL3
  OHOS backend; the renderer itself lives inside CangHui's `DesktopApp` loop.

## What It Does Not Prove

- No HAP is built, signed, installed, or replayed here.
- Foreground device pixels are not claimed: the 2026-11-12 device run used `aa pre-start`
  (screen locked) and captured a renderer frame, not a foreground-window screenshot.
- Cangjie OHOS target modules are required to compile the Cangjie side; a host
  with only `darwin_aarch64_cjnative` cannot produce the `arm64-v8a` package.

## Prerequisites

| Need | Why | Check |
|---|---|---|
| Framework checkout | consumer dependency and projection source | `git -C <CangHui> rev-parse HEAD` |
| Prepared provider | SDL3 OHOS libs + generated namespace adapter | `<provider>/sdl/.sdl3-ohos/` has 4 `.so` files |
| Repo-local `cuic` | the installed CLI may lag the framework version | `./tools/cuic/bin/cuic --help` |
| DevEco Studio + OpenHarmony SDK + hvigor + hdc | HAP build/install | `cuic doctor harmony` |
| Cangjie OHOS target modules | compile the Cangjie side to `arm64-v8a` | `ls <cangjie-sdk>/modules` |
| An authorized device | attach/frame replay | `hdc list targets` |

## Command Ladder

Run from this directory. Replace the two paths with your own checkout.

```bash
export CANGHUI_FRAMEWORK_ROOT=/path/to/CangHui
export CANGHUI_PROVIDER=/path/to/CangHUI-provider      # HarmonyHap/CangHUI

# 1. Prepare the provider once (skip when sdl/.sdl3-ohos already exists).
(cd "$CANGHUI_PROVIDER" && ./scripts/prepare-harmony.sh)

# 2. Materialize the consumer projection with the repo-local CLI.
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" prepare harmony . --provider "$CANGHUI_PROVIDER"

# 3. Check host/platform readiness; the device line is expected to be degraded
#    until a device is authorized.
"$CANGHUI_FRAMEWORK_ROOT/tools/cuic/bin/cuic" doctor harmony
```

Expected output of step 2 (one line, trimmed):

```text
Harmony projection ready (canghui.harmony-projection/v1)
Output: .canghui/generated/harmony
Receipt: {"protocol":"canghui.harmony-projection/v1", ... "targetPackage":"canghui_harmony_min",
          "limitations":["accessibility-actions-field-gated","device-ime-field-gated",
                         "signing-and-product-permissions-owned-by-consumer"]}
```

Re-running step 2 with identical inputs is idempotent: the receipt digest does
not change (verified on 2026-11-09).

Generated tree:

```text
.canghui/generated/harmony/
├── cangjie/src/views.cj, entry.cj        # projected product source
├── host/CangHuiHost.ets                  # surface/tick/pointer/key mailbox host
├── host/CangHuiTextInputHost.ets         # IME/focus/caret session contract
├── host/CangHuiAbilityHost.ets           # ability lifecycle + environment
├── host/module.json5.fragment            # merge into the consumer module.json5
├── native/include/CangHuiHarmonyXComponentHost.h   # versioned C ABI
├── native/provider/pack/                 # 4 .so + cmake config + licenses
└── canghui-harmony-projection-receipt.json
```

## Turning It Into a HAP

`cuic stage harmony` automates steps 1–4 below and produces an unsigned HAP:

```bash
export CANGHUI_OHOS_CANGJIE_HOME=~/.cangjie-sdk/6.1/cangjie
export CANGHUI_HARMONY_PROVIDER=/path/to/CangHUI-provider
/path/to/CangHui/tools/cuic/bin/cuic stage harmony .      # -> dist/harmony
```

The generated page and bridge are the default contract; `arkts/` and `native/`
here are the hand-written equivalents, kept as reference for products that need
a custom page.

Generated page (`entry/src/main/ets/pages/Index.ets`):

```ts
XComponent({ id: 'canghui-surface', type: XComponentType.SURFACE,
             libraryname: 'canghui_surface_bridge' })
  .onLoad(() => { startApp('960', '640', '1.0') })
```

`libraryname` makes ArkUI load `libcanghui_surface_bridge.so` and hand its
`OH_NativeXComponent` to module init, so no `surfaceId` crosses from ArkTS. The
generated bridge registers `OnSurfaceCreated/Changed/Destroyed`, reads the vp
size with `OH_NativeXComponent_GetXComponentSize`, publishes it through the
provider's exported `CangHUI_OHOS_SurfacePublish`, clears with
`CangHUI_OHOS_SurfaceClear` on destroy, and exports `surfaceState()` for device
replay (`attached/width/height/scale/publishes/registry`).

Two rules for a custom page: the provider exports only
`CangHUI_OHOS_SurfacePublish/Read/Clear/Attached` (the generated
`CangHuiHarmonyXComponentHost.h` ABI is not exported by
`libcanghui_ohos_surface.so`), and ArkTS `@Entry build()` needs one container
root. Then build with hvigor, sign, `hdc install`, and verify the surface replay.

## Failure Diagnosis

| Symptom | Cause | Fix |
|---|---|---|
| `Harmony provider framework mismatch: expected 0.17.0, got 0.18.0` | the CLI on `PATH` is older than the framework checkout | use `<CangHui>/tools/cuic/bin/cuic` |
| `CangHui dependency is not resolved` | no `[dependencies].chui` and no `CANGHUI_FRAMEWORK_ROOT` | set the dependency path or the env var |
| `Harmony provider artifact ... must be a regular file` | provider pack incomplete or symlinked | re-run `prepare-harmony.sh` |
| `device visibility: No hdc target` | no authorized device | `hdc list targets`, authorize the device |
| Cangjie link error for `arm64-v8a` | Cangjie SDK lacks OHOS modules | install an OHOS-capable Cangjie SDK on the build host |

## Negative-Case Checklist

Run these against a real device once one exists; each must fail visibly instead
of drawing a stale or partially composed frame:

1. Destroy the surface while the loop runs, then recreate it → new generation.
2. Replay a frame with a retired generation → `HARMONY_BRIDGE_STALE_GENERATION`.
3. Pass a non-positive or oversized scale → `HARMONY_BRIDGE_INVALID_ARGUMENT`.
4. Resize during a frame → surface revision changes, renderer re-attaches.
5. Block the UI thread for a full frame period → no frame accepted for that
   interval; the next accepted frame must not reuse the stale timestamp.
6. Detach the renderer, keep sending frames → frames accepted, no pixels.

## Files

| File | Role |
|---|---|
| `canghui.toml` | application identity + `[harmony]` projection inputs |
| `cjpm.toml` | `chui` dependency from this checkout |
| `src/views.cj`, `src/entry.cj` | product view + Harmony entry (`DesktopApp`) |
| `src/main.cj` | desktop preview entry (excluded from projection) |
| `arkts/CangHuiSurfacePage.ets` | XComponent page using the generated host |
| `native/canghui_surface_bridge.cpp` | OHNativeWindow → SDL surface properties |
