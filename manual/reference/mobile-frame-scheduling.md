# Mobile frame scheduling diagnostics

> Recording: see [native recording](native-recording.zh-CN.md) for `CANGHUI_RECORD_PIPE` and
> `cuic prntrec`.

`MobileWidgetRuntime` and `UiContext` expose non-consuming scheduling queries and an opt-in,
bounded diagnostic log so a host can tell why a display tick rendered or was skipped.

## Non-consuming queries

`UiContext.frameRequestPending()`, `frameNeededAt(nowMs)` and `nextFrameDelayMs(nowMs)` read the
pending request without clearing it. `MobileWidgetRuntime` delegates these and adds:

- `needsFrameAt(nowMs)`: first frame, pending request or due scheduled request, a `State` write
  since the last rendered frame, a changed surface generation, input events, `setBody` or
  `setRetainedScene`.
- `pendingFrameReasons(nowMs)`: the names behind `needsFrameAt`, including `state_write` and
  `surface_change`.
- `frameRequestPending()`, `frameNeededAt(nowMs)`, `nextFrameDelayMs(nowMs)`.

These queries never mutate the demand mask. `takeFrameDemandMask()` remains read-and-clear and
belongs to the receipt path, not to a host's skip gate.

`MobileWidgetRuntime.renderFrame` consumes the pending request at the frame boundary and
snapshots the demand mask without clearing it; requests raised while the tree handles or draws
that frame belong to the next frame.

## Opt-in log

`enableSchedulingDiagnostics(maxEntries)` (1..4096, default 128) turns on a bounded log of
`FrameScheduleEntry` records. It is off by default and dropped entries are counted. Each entry
carries `outcome`, `elapsedMs`, `frameId`, `demandMask`, `presentedCount` and `presentedSource`.

- `FrameScheduleOutcome`: `Rendered`, `SkippedNoRequest`, `DeferredScheduled`,
  `SkippedHostInactive`, `RefusedStaleSurface`.
- `PresentedCountSource`: `HostPresented`, `HostSubmitted`, `HostDrawable`, `FrameworkRendered`,
  `Unverified`. A number without a stated source is not recorded as a presented count.
- `FrameScheduleEntry.describe()` emits the stable `canghui.frame.schedule.v1` line.

`recordFrameSchedule(outcome, elapsedMs, frameId!, demandMask!, presentedCount!, presentedSource!)`
lets a host append its own observation (for example `SkippedNoRequest` or `SkippedHostInactive`)
while diagnostics are enabled. Rendered and stale-surface refusals are recorded automatically.

## Demand reasons in core

Frame requests raised inside `chui.core` now carry their real reason instead of `Unspecified`:
animations and pulses (`Animation`), `FrameHandler` keep-alive (`FrameHandler`), long-press wait
and ink ripples (`InputFeedback`), rotation changes (`Rotation`), scheduled deadlines
(`ScheduledFrame`), plus the existing scroll (`ScrollMotion`), tooltip (`Tooltip`), toast
(`Toast`) and bounded lazy-list wakeups. A caller that still does not state a reason keeps
`Unspecified` verbatim.

## Mobile render order

`MobileWidgetRuntime.renderFrame` now clears stale overlays/tooltips and paints ink ripples,
the tooltip (when no dialog is open) and active overlays above the tree, in the same order as
the desktop loop. Pointer events update `mouseX`/`mouseY`, route to open overlays first and then
to the tree; pointer release clears drag/press state.
