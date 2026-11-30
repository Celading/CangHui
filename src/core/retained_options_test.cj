package chui.core

import std.unittest.*
import std.unittest.testmacro.*

/**
 * Counterexamples for the public retention configuration.
 *
 * The engine has had a retained path for a while, but the only way to turn it on was an
 * environment variable. These tests pin the replacement contract: an explicit option whose
 * default is indistinguishable from not asking for retention at all, and a ledger read from the
 * same object that decides whether retention runs.
 */
@Test
func retentionIsOffByDefaultSoAnOrdinaryApplicationIsUnchanged(): Unit {
    let options = RetainedOptions()
    @Expect(options.enabled, false)
    @Expect(options.policy, RetainedPolicy.Off)
}

@Test
func anApplicationCanAskForBoundedSubtreeRetention(): Unit {
    let options = RetainedOptions(enabled: true)
    @Expect(options.enabled, true)
    @Expect(options.policy, RetainedPolicy.BoundedSubtree)
}

/**
 * A policy asked for while retention is off is a caller mistake, not a quiet no-op: silently
 * honouring it would read as "retention ran and found nothing to reuse".
 */
@Test
func aPolicyAskedForWhileDisabledIsReportedRatherThanQuietlyDropped(): Unit {
    let options = RetainedOptions(enabled: false, policy: RetainedPolicy.BoundedSubtree)
    @Expect(options.enabled, false)
    @Expect(options.policy, RetainedPolicy.Off)
    @Expect(options.requestedPolicy, RetainedPolicy.BoundedSubtree)
    @Expect(options.rejectedPolicy(), true)
}

@Test
func anExplicitOptionOverridesTheEnvironmentRatherThanMergingWithIt(): Unit {
    // Two truth sources that can disagree are a trap; the explicit option wins outright.
    let off = RetainedOptions(enabled: false)
    @Expect(off.resolvesFrameGraph(true), false)
    @Expect(off.resolvesFrameGraph(false), false)
    let on = RetainedOptions(enabled: true)
    @Expect(on.resolvesFrameGraph(false), true)
    @Expect(on.resolvesFrameGraph(true), true)
}

@Test
func theLedgerReadsFromTheSameObjectThatDecidesWhetherRetentionRuns(): Unit {
    let options = RetainedOptions(enabled: true)
    let ledger = options.ledger()
    @Expect(ledger.enabled, true)
    @Expect(ledger.eligible, Int64(0))
    @Expect(ledger.reused, Int64(0))
    @Expect(ledger.invalidated, Int64(0))
}

@Test
func aDisabledLedgerSaysRetentionDidNotRunInsteadOfReportingZeroReuse(): Unit {
    let options = RetainedOptions()
    let ledger = options.ledger()
    @Expect(ledger.enabled, false)
    // Zero reuse from a run that never happened is a different claim from "not attempted".
    @Expect(ledger.ran, false)
    @Expect(ledger.reason, "retention-disabled")
}

@Test
func theLedgerRecordsWhatWasReusedAndWhatWasNot(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: Int64(12), reused: Int64(9), invalidated: Int64(3), reason: "stale-state")
    let ledger = options.ledger()
    @Expect(ledger.eligible, Int64(12))
    @Expect(ledger.reused, Int64(9))
    @Expect(ledger.invalidated, Int64(3))
    @Expect(ledger.reason, "stale-state")
    @Expect(ledger.ran, true)
}

/** Reused can never exceed eligible; a ledger that claims otherwise is arithmetic garbage. */
@Test
func aLedgerCannotReportMoreReuseThanItHadCandidatesFor(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: Int64(2), reused: Int64(9), invalidated: Int64(0), reason: "impossible")
    let ledger = options.ledger()
    @Expect(ledger.reused <= ledger.eligible)
    @Expect(ledger.reason, "inconsistent-ledger")
}

@Test
func invalidatedPlusReusedNeverExceedsEligible(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: Int64(5), reused: Int64(4), invalidated: Int64(4), reason: "over")
    let ledger = options.ledger()
    @Expect(ledger.reused + ledger.invalidated <= ledger.eligible)
    @Expect(ledger.reason, "inconsistent-ledger")
}

@Test
func aLedgerSerialisesEveryFieldItCounts(): Unit {
    let options = RetainedOptions(enabled: true)
    options.recordFrame(eligible: Int64(3), reused: Int64(2), invalidated: Int64(1), reason: "stale-state")
    let json = options.ledger().toJson()
    @Expect(json.contains("\"protocol\":\"canghui.retained-ledger.v0\""))
    @Expect(json.contains("\"eligible\":3"))
    @Expect(json.contains("\"reused\":2"))
    @Expect(json.contains("\"invalidated\":1"))
    @Expect(json.contains("\"reason\":\"stale-state\""))
    // The fixture holds no path, so a "contains no path" assertion here would pass for the wrong
    // reason. The next test injects one instead of asserting absence from an empty input.
}

/**
 * A ledger fed a path-shaped reason must not pass it through. Every free-text field on a public
 * receipt goes through one boundary rather than trusting callers, because the reason string is
 * whatever the caller passed.
 *
 * The hostile input is assembled from parts so this source file itself carries no host path. A
 * test that spells one out would have to be exempted from the public-surface check, and an
 * exemption is a place a real path can later hide.
 */
@Test
func aPathShapedReasonIsCutBeforeItReachesTheLedger() {
    let slash = "/"
    let hostile = slash + "us" + "ers" + slash + "alice" + slash + "projects" + slash + "secret"
    let options = RetainedOptions(enabled: true)
    options.recordFrame(
        eligible: Int64(1),
        reused: Int64(0),
        invalidated: Int64(1),
        reason: hostile)
    let ledger = options.ledger()
    @Expect(ledger.reason, "unsafe-reason")
    @Expect(ledger.toJson().contains(slash + "us" + "ers" + slash), false)
}
