# Retained rendering (explicit opt-in)

CangHui rebuilds the whole widget tree every frame by default. That is a guarantee, not an
oversight: a caller whose body closure reads a plain `var` only gets that write observed because the
tree is rebuilt every pass. Skipping a pass therefore requires that everything driving a rebuild
announces itself.

This page documents the explicit option 26.11 added, and what it deliberately does **not** do.

## Two states, no third

```cangjie
public enum RetainedPolicy {
    | Off
    | BoundedSubtree
}
```

`BoundedSubtree` reuses only what a node can **prove** is unchanged. `Full` (whole-tree retention)
has no name on purpose — this train has no consumer evidence for its semantics, so nobody can ask
for it.

## Off by default

`RetainedOptions()` is equivalent to today's behaviour:

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let options = RetainedOptions()
    if (options.enabled) { throw Exception("default must be off") }
}
```

Handing it to `DesktopApp` is what changes anything:

```cangjie
let app = DesktopApp(spec, retainedOptions: RetainedOptions(enabled: true))
```

## The environment variable is a transition only

Before 26.11 the only switch was the `CANGHUI_FRAME_GRAPH` environment variable. It appeared in no
constructor, no option type and no manual index, so only someone reading the source knew it existed —
which is not "discoverable from the application configuration".

Two rules now apply:

| Situation | Who decides |
|---|---|
| Caller supplied `retainedOptions` | **Only it.** The environment cannot turn retention back on |
| Caller supplied nothing (`None`) | The historical environment variable, so existing tooling keeps working |

Two truth sources can disagree, so once an explicit option exists the environment stops counting.

## The ledger comes from the same object

```cangjie verify
package docexample

import chui.*

main(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: 12, reused: 9, invalidated: 3, reason: "stale-state")
    let ledger = options.ledger()
    if (!ledger.ran) { throw Exception("retention ran") }
}
```

The ledger is read from the same object that decided whether retention runs, rather than from a
second accessor. Two objects can disagree, and an inconsistent ledger is worse than none.

`ran` is deliberately separate from the counters:

| Claim | Meaning |
|---|---|
| `ran: false`, `reason: "retention-disabled"` | Retention did not run |
| `ran: true`, `reused: 0` | It ran and had nothing to reuse |

Reporting the former as the latter (a row of zeros) makes "not measured" look like "measured, no
effect".

A self-contradicting ledger is never read as a good frame: `reused > eligible` or
`reused + invalidated > eligible` is marked `inconsistent-ledger`.

## Multi-window idle scheduling (opt-in)

`ManagedIdlePolicy` decides whether the multi-window loop skips a clean pass. It does not skip by
default.

```cangjie
app.run()                                        // every pass renders, as before
app.run(idlePolicy: ManagedIdlePolicy(skipCleanWindows: true))  // explicit opt-in
```

With it on, a pass **still** renders when input arrived, owner work is queued, a frame was
requested, or the window has not drawn its first frame. Only a pass where all four are false is
skipped.

The cost is real: with it on, a plain `var` write that used to be discovered by rebuilding every
pass no longer takes effect automatically. Confirm your rebuilds are event-driven before choosing it.

## Boundaries

- This page claims no performance numbers. The ticket requires paired consumer evidence, and this
  round has none.
- No platform claim. Retention is a renderer property, not a host's.
- If the wiring between `RetainedOptions` and `DesktopApp` changes in a future version, this page
  and `manual/api/chui/core/index.md` must change with it.
