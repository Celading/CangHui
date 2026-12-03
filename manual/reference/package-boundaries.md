# Package boundaries

CangHui ships as one core package and a set of optional modules. This page states the rule that
separates them, the direction dependencies may point, and which module owns which licence.

`import chui.*` re-exports the core. Optional modules are separate packages with their own imports.

## The rule

**An optional package may depend on the core. The core never depends on an optional package.**

This is not style. Installing `chui` must not install a visual module, a compute backend or a
symbol set into a consumer that asked for none of them. If the core depended on the glass module,
every product would carry it, and no consumer could opt out.

`scripts/check-package-boundary.py` reads the manifests and enforces it, so a quiet addition fails
the build rather than depending on a reviewer noticing.

`scripts/test-package-independence.py` separately builds every optional package in its own target
directory. It distinguishes a compiled package from a package blocked on declared external native
supply. Scene3D requires `CANGHUI_SCENE3D_BGFX_MACOS_NATIVE_DIR`; without that directory its
source is checked but no independent build is claimed.

## What is optional

| Package | Kind | Depends on core | Independently installable |
| --- | --- | --- | --- |
| `packages/kit` | design-system and control composition | yes | yes |
| `packages/style-liquid-glass` | optional visual module, experimental | yes | yes |
| `packages/scene3d-bgfx` | optional compute/render backend | yes | source-ready; native supply required |
| `packages/symbol-ant` | symbol set | yes | yes |
| `packages/symbol-arco` | symbol set | yes | yes |
| `packages/symbol-material` | symbol set | yes | yes |
| `packages/gallery-components` | gallery aggregate | yes | **no — by design** |

The gallery is an aggregate: it composes the symbol packages rather than re-implementing them, so
it is the one module whose dependencies on other optional modules are the point.

Liquid Glass is **optional and experimental**. It is not the default theme, it is not part of the
core dependency graph, and `canghui_kit` does not bundle it.

## What the core owns

The core keeps the provider-neutral contracts and everything a consumer needs without choosing a
look:

- controls, layout, density, focus and accessibility
- host, input and lifecycle contracts
- generic material contracts
- evidence states and frame records
- diagnostics contracts (a platform adapter lives outside; the contract does not)

A module owns its own visual, accessibility, fallback and performance evidence. Core keeps the
semantics; a module ships the appearance.

## Dependency direction

```
        consumer application
                |
    +-----------+-----------+
    |           |           |
  kit      style-liquid   symbol-*
    |           |           |
    +-----------+-----------+
                |
              chui  (core)
                |
               sdl
```

An arrow points at what is depended on. There is no arrow from `chui` upward.

## Licence ownership

| Package | Licence | Why |
| --- | --- | --- |
| `chui` core | Apache-2.0 | the shipped framework |
| `sdl` binding | Apache-2.0, with SDL and codec notices in `THIRD_PARTY_NOTICES.md` | wraps native libraries |
| optional modules | Apache-2.0 | same terms as the core |

A module may not introduce a licence the core does not already carry without its own audit entry.
`scripts/audit-license-safety.py` inventories the closure.

## Verifying a boundary claim

```bash
python3 scripts/check-package-boundary.py
python3 scripts/test-package-independence.py
```

It prints the graph it read and fails on any of:

- the core depending on an optional package;
- an optional package not depending on the core;
- a non-aggregate optional package depending on another optional package;
- a core source importing an optional package by module path.

## Limits

- The gate reads manifests and imports. It does not prove a module is *usable* on every platform;
  that needs the platform receipt each module owns.
- An independent build proves the package's own source and path dependencies compile in isolation.
  It does not prove a platform runtime when an explicitly declared native provider is absent.
- A new optional package must be added to the gate's table before the boundary claim covers it.
