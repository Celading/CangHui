# Frame record

`FrameRecord` is the versioned per-frame contract for timing evidence. It keeps a measured value
distinct from a missing, refused, or rejected observation.

```cangjie
import chui.*

let timings = FrameTimings(
    build: FrameDuration.measured(nanos: 100),
    layout: FrameDuration.unmeasured(),
    event: FrameDuration.unmeasured(),
    begin: FrameDuration.measured(nanos: 30),
    tree: FrameDuration.measured(nanos: 2500),
    resolve: FrameDuration.measured(nanos: 400),
    present: FrameDuration.measured(nanos: 500),
    commandSubmission: FrameDuration.unmeasured(),
    gpuCompletion: FrameDuration.unmeasured())
```

`FrameDuration.measured(nanos: 0)` prints `verified:0`. `FrameDuration.unmeasured()` prints
`unverified` and returns no numeric value. `refused()` and `rejected()` preserve their separate
meanings for evidence consumers.

`FrameRecord.describe()` emits the stable `canghui.frame.record.v1` line format. The record carries
the frame identity, surface generation, host timestamps, refresh rate, deadline result, demand
mask, backend, display scale, supersampling, clock source, and framework and host-owned phases.

`FrameTimings.measuredFrameworkNanos()` is a partial sum. Always inspect
`measuredFrameworkPhaseCount()` and `frameworkIsComplete()` before comparing totals.

The type is a data contract. A host must construct records from measurements it actually owns.
Missing host wiring remains explicitly unverified until a platform adapter supplies those fields.
