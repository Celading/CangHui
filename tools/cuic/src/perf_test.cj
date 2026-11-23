package cuic

import std.fs.{Directory, Path, exists, removeIfExists}

/*
 * `cuic perf` counterexamples.
 *
 * The command is a control plane, not a sampler. cuic is a zero-dependency package and cannot
 * hold a `PerfSession`; doing so would pull the framework into the CLI and, worse, let a command
 * invent samples no host produced. So this surface manages the lifecycle and renders a receipt,
 * and every metric it did not receive from a host stays `unverified`.
 *
 * These tests drive the parse/dispatch layer and the state file directly, matching how the rest
 * of this package is tested: `runCuic` prints, and a test that captured stdout would be testing
 * the terminal rather than the contract.
 */

@When[debug]
private func perfScratchHome(name: String): String {
    let root = "/tmp/cuic-perf-test-" + name
    // A previous run's teardown may have failed; clear the two known levels first so the fixture
    // starts from a known state instead of erroring on "already exists".
    perfCleanup(root)
    Directory.create(Path(root), recursive: true)
    root
}

// `removeIfExists` refuses a non-empty directory, so the two known levels are removed bottom-up
// rather than assumed recursive. A cleanup that throws would fail the test on its own teardown
// instead of on its subject, which is how a real assertion gets hidden.
@When[debug]
private func perfCleanup(root: String): Unit {
    let perf = root + "/perf"
    if (exists(perf)) {
        for (entry in Directory.readFrom(Path(perf))) {
            let path = perf + "/" + entry.name
            if (exists(path)) {
                removeIfExists(path)
            }
        }
        removeIfExists(perf)
    }
    removeIfExists(root)
}

@When[debug]
@Test
func perfParsesItsFourActionsAndRejectsAnythingElse(): Unit {
    @Expect(parsePerfAction("start").isSome())
    @Expect(parsePerfAction("snapshot").isSome())
    @Expect(parsePerfAction("stop").isSome())
    @Expect(parsePerfAction("overlay").isSome())
    @Expect(parsePerfAction("status").isSome())
    @Expect(parsePerfAction("restart").isNone())
    @Expect(parsePerfAction("").isNone())
}

@When[debug]
@Test
func perfRequiresATargetAndRejectsAnUnknownOne(): Unit {
    // `--target` is required here, unlike `dev`: a perf receipt without a target cannot be
    // compared with any other, so silently defaulting to the host would produce an
    // authoritative-looking number for a platform nobody named.
    @Expect(perfTargetOf([]).isNone())
    let missing = try {
        perfTargetOf(["--target"])
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(missing)
    @Expect(perfTargetOf(["--target", "macos"]).isSome())
    let threw = try {
        perfTargetOf(["--target", "nosuchtarget"])
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(threw)
    @Expect(perfTargetOf(["--target", "ios"]).getOrThrow(), "ios")
}

@When[debug]
@Test
func aSessionIsEmptyBeforeStart(): Unit {
    let home = perfScratchHome("empty")
    let state = perfReadState(home, "macos")
    @Expect(state.isNone())
    perfCleanup(home)
}

@When[debug]
@Test
func startingRecordsTheTargetAndRevisionAndNothingElse(): Unit {
    let home = perfScratchHome("start")
    perfStart(home, "macos", "abc123")
    let state = perfReadState(home, "macos").getOrThrow()
    @Expect(state.target, "macos")
    @Expect(state.revision, "abc123")
    @Expect(state.recorded, 0)
    @Expect(state.samples.isEmpty())
    perfCleanup(home)
}

@When[debug]
@Test
func aDuplicateStartFailsInsteadOfResettingSamples(): Unit {
    // Resetting on a second start would silently discard the evidence the first run collected.
    let home = perfScratchHome("dup")
    perfStart(home, "macos", "rev1")
    let threw = try {
        perfStart(home, "macos", "rev2")
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(threw)
    @Expect(perfReadState(home, "macos").getOrThrow().revision, "rev1")
    perfCleanup(home)
}

@When[debug]
@Test
func snapshotAfterStopRetainsNothing(): Unit {
    // The same shape as a stale CI receipt being read as this run's result: after stop there is
    // no session, so a snapshot must say so rather than render an empty-but-official table.
    let home = perfScratchHome("stop")
    perfStart(home, "macos", "rev1")
    perfStop(home, "macos")
    @Expect(perfReadState(home, "macos").isNone())
    let line = perfSnapshotLine(perfReadState(home, "macos"), "macos")
    @Expect(line.contains("state=stopped"))
    @Expect(!line.contains("recorded=1"))
    perfCleanup(home)
}

@When[debug]
@Test
func aSnapshotNeverInventsAZeroForAHostMetric(): Unit {
    // The rule the GuardKit contract is built on: `unverified` is an admission, `0` is a claim.
    // This command receives no host metrics at all, so every metric must read unverified.
    let home = perfScratchHome("zero")
    perfStart(home, "macos", "rev1")
    let line = perfSnapshotLine(perfReadState(home, "macos"), "macos")
    @Expect(!line.contains("avg_ns=0"))
    @Expect(line.contains("state=running"))
    perfCleanup(home)
}

@When[debug]
@Test
func theSnapshotNamesItsTargetAndMode(): Unit {
    // A perf number without build mode and target cannot be compared with any other.
    let home = perfScratchHome("shape")
    perfStart(home, "ios", "rev9")
    let line = perfSnapshotLine(perfReadState(home, "ios"), "ios")
    @Expect(line.contains("target=ios"))
    @Expect(line.contains("mode=debug"))
    @Expect(line.contains("revision=rev9"))
    perfCleanup(home)
}

@When[debug]
@Test
func overlayStateIsASessionScopedQuery(): Unit {
    let home = perfScratchHome("overlay")
    perfStart(home, "macos", "rev1")
    @Expect(perfOverlayStatus(home, "macos"), "off")
    perfOverlayOn(home, "macos")
    @Expect(perfOverlayStatus(home, "macos"), "on")
    perfOverlayOff(home, "macos")
    @Expect(perfOverlayStatus(home, "macos"), "off")
    perfCleanup(home)
}

@When[debug]
@Test
func overlayWithoutASessionFailsInsteadOfReportingOff(): Unit {
    // "off" and "no session" are different answers. Collapsing them would let a caller believe it
    // turned off an overlay that was never on.
    let home = perfScratchHome("overlay-none")
    let threw = try {
        perfOverlayOn(home, "macos")
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(threw)
    perfCleanup(home)
}

@When[debug]
@Test
func aBadBudgetIsRejectedStructurally(): Unit {
    @Expect(parsePerfBudget("1024").getOrThrow(), 1024)
    @Expect(parsePerfBudget("0").getOrThrow(), 0)
    @Expect(parsePerfBudget("-1").isNone())
    @Expect(parsePerfBudget("abc").isNone())
    @Expect(parsePerfBudget("").isNone())
}

@When[debug]
@Test
func stateIsKeyedByTargetSoTwoPlatformsDoNotClobberEachOther(): Unit {
    let home = perfScratchHome("targets")
    perfStart(home, "macos", "m1")
    perfStart(home, "ios", "i1")
    @Expect(perfReadState(home, "macos").getOrThrow().revision, "m1")
    @Expect(perfReadState(home, "ios").getOrThrow().revision, "i1")
    perfCleanup(home)
}

@When[debug]
@Test
func theCommandPathAcceptsTheOptionsItDocuments(): Unit {
    // The gap this pins: the helpers were tested, the command was not, so `--revision` and a
    // trailing `overlay on` were rejected as unknown options in a real invocation while every
    // unit test stayed green. These assertions go through `perfCommand` itself.
    let home = perfScratchHome("cmd-options")
    @Expect(perfCommand(["perf", "start", "--target", "macos", "--revision", "abc",
        "--budget", "64", "--home", home], 1) == 0)
    @Expect(perfReadState(home, "macos").getOrThrow().revision, "abc")
    // A second start through the command must fail, not reset.
    let duplicate = try {
        perfCommand(["perf", "start", "--target", "macos", "--home", home], 1)
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(duplicate)
    @Expect(perfCommand(["perf", "overlay", "on", "--target", "macos", "--home", home], 1) == 0)
    @Expect(perfOverlayStatus(home, "macos"), "on")
    @Expect(perfCommand(["perf", "overlay", "off", "--target", "macos", "--home", home], 1) == 0)
    @Expect(perfCommand(["perf", "snapshot", "--target", "macos", "--home", home], 1) == 0)
    @Expect(perfCommand(["perf", "stop", "--target", "macos", "--home", home], 1) == 0)
    perfCleanup(home)
}

@When[debug]
@Test
func theEqualsFormAndTheSeparatedFormAgreeOnTheCommandPath(): Unit {
    let home = perfScratchHome("cmd-equals")
    @Expect(perfCommand(["perf", "start", "--target=ios", "--revision=r1", "--home=" + home], 1) == 0)
    @Expect(perfReadState(home, "ios").getOrThrow().revision, "r1")
    perfCleanup(home)
}
