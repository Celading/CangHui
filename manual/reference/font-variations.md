# Variable-font axes

`FontVariations` asks a variable font for a continuous axis value — weight, optical size, width,
slant or italic. It is separate from [`FontFeature`](#relationship-to-fontfeature) on purpose, and
this backend currently applies neither. This page explains what that means for a caller.

`import chui.*` re-exports every type on this page.

## Asking for an axis

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let requested = FontVariationSet(variations: [
        FontVariation(FontAxis.Weight, 620.0),
        FontVariation(FontAxis.OpticalSize, 17.0),
    ])
    println(requested.describe())
    println(requested.allApplied())
}
```

## What this backend actually does

Every axis resolves to `FontAxisStatus.Unsupported`. The text backend creates runs through the
platform TTF surface and exposes no variation-axis entry point, so no value is applied.

That is a truthful report rather than a placeholder. A caller that reads `allApplied()` before
relying on a weight gets `false` and can choose a fallback — set a separate bold face, use a larger
size, or accept the default weight. The alternative, silently accepting the value, ships a screen
whose headings quietly ignored their requested weight.

`fontAxisStatus(axis)` answers the same question without building a set. Ask it when you need to
know "may I rely on this axis here" regardless of whether you requested it.

## Three states, not two

| Status | Meaning | Who can fix it |
| --- | --- | --- |
| `Applied` | The renderer set the axis. | — |
| `Unavailable` | The value is not one a font could interpolate (NaN, ±`Float32.Max` or beyond). | The caller |
| `Unsupported` | The backend has no axis entry point at all. | The platform |

The `Unavailable` / `Unsupported` split matters: a malformed value is a caller error, and reporting
it as a platform limitation would hide a bug behind something the caller cannot change. Both are
reported rather than thrown, because a missing axis should degrade a design, not abort a frame.

## Axis tags and ranges

`FontAxis.tag()` returns the four-character identifier a font's `fvar` table uses:

| Axis | Tag |
| --- | --- |
| `Weight` | `wght` |
| `OpticalSize` | `opsz` |
| `Width` | `wdth` |
| `Slant` | `slnt` |
| `Italic` | `ital` |

Values are plain numbers rather than a typed scale, because axis ranges are font-specific: weight
runs 100–900 on most text families and 0–1000 on some display faces. Only a renderer reading the
font's own bounds can validate a value, so validation belongs there rather than in a type that
would have to guess a range.

## Relationship to `FontFeature`

They stay separate namespaces:

- A **feature** is a switch the font either has or does not (tabular figures, ligatures, small caps).
- An **axis** is a continuous value a variable font interpolates.

Collapsing them would make "give me weight 620" indistinguishable from "turn ligatures on", and the
failure modes differ: a missing feature is a no-op, while an out-of-range axis value is a request
the renderer must reject rather than clamp silently. A `FontVariationSet` never implies any
`FontFeature`, and vice versa.

## Limits

- No axis is applied by this backend. `allApplied()` is only `true` when the set is empty.
- No platform claim is made here: axis support is a property of the text backend, not the host.
- A repeated axis keeps its first value. Two values for one axis have no defined application order,
  so the earlier request wins rather than letting iteration order decide.
