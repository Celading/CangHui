package cuic

import std.collection.ArrayList

import std.fs.{Directory, File, Path, exists, removeIfExists}

/*
 * The acceptance ladder: what a bounded packet must prove before it can be called done.
 *
 * The problem this addresses is specific and measured. Recent packets came back with an
 * implementation commit, green unit tests, and a production entry nobody had wired — three of them
 * in one day (a recursive decoder, a gate the render path never consulted, a digest missing a field
 * its own comment claimed). Each looked finished. The ladder exists so "green test" cannot stand in
 * for "the thing a user touches works".
 *
 * Two of these stages are already executable: `scripts/ci-audit.sh` runs the gates, and the
 * consumer build gate compiles a real downstream project. This file covers the classification half:
 * a packet's own record has to name which rungs it actually climbed, and a packet that claims a
 * rung it did not climb must be refused rather than summarised.
 */

/** One rung of the acceptance ladder, in the order a packet climbs them. */
enum AcceptanceRung {
    | IssueReadback
    | RedCounterexample
    | ShadowImplementation
    | TargetedAndFullTests
    | PublicSurfaceAndReleaseGates
    | ConsumerReplay
    | PlatformReceipt
    | DiffAndHistoryReview
    | ReceiverReceipt
    | BrokerSettlement

    func label(): String {
        match (this) {
            case IssueReadback => "issue-readback"
            case RedCounterexample => "red-counterexample"
            case ShadowImplementation => "shadow-implementation"
            case TargetedAndFullTests => "targeted-and-full-tests"
            case PublicSurfaceAndReleaseGates => "public-surface-and-release-gates"
            case ConsumerReplay => "consumer-replay"
            case PlatformReceipt => "platform-receipt"
            case DiffAndHistoryReview => "diff-and-history-review"
            case ReceiverReceipt => "receiver-receipt"
            case BrokerSettlement => "broker-settlement"
        }
    }

    /** Enums are not Equatable by default in this language; compare the stable label. */
    public operator func ==(other: AcceptanceRung): Bool { this.label() == other.label() }

    public operator func !=(other: AcceptanceRung): Bool { !(this == other) }

    static func parse(value: String): ?AcceptanceRung {
        // Explicit match rather than a scan over the array: the array is a top-level binding and
        // referring to it from inside the enum body reads it before it is defined.
        match (value) {
            case "issue-readback" => Some(AcceptanceRung.IssueReadback)
            case "red-counterexample" => Some(AcceptanceRung.RedCounterexample)
            case "shadow-implementation" => Some(AcceptanceRung.ShadowImplementation)
            case "targeted-and-full-tests" => Some(AcceptanceRung.TargetedAndFullTests)
            case "public-surface-and-release-gates" =>
                Some(AcceptanceRung.PublicSurfaceAndReleaseGates)
            case "consumer-replay" => Some(AcceptanceRung.ConsumerReplay)
            case "platform-receipt" => Some(AcceptanceRung.PlatformReceipt)
            case "diff-and-history-review" => Some(AcceptanceRung.DiffAndHistoryReview)
            case "receiver-receipt" => Some(AcceptanceRung.ReceiverReceipt)
            case "broker-settlement" => Some(AcceptanceRung.BrokerSettlement)
            case _ => None
        }
    }
}

let ACCEPTANCE_RUNG_ALL: Array<AcceptanceRung> = [
    AcceptanceRung.IssueReadback,
    AcceptanceRung.RedCounterexample,
    AcceptanceRung.ShadowImplementation,
    AcceptanceRung.TargetedAndFullTests,
    AcceptanceRung.PublicSurfaceAndReleaseGates,
    AcceptanceRung.ConsumerReplay,
    AcceptanceRung.PlatformReceipt,
    AcceptanceRung.DiffAndHistoryReview,
    AcceptanceRung.ReceiverReceipt,
    AcceptanceRung.BrokerSettlement,
]

/**
 * What a packet record says it did.
 *
 * `claimed` is what the author asserts; `evidenced` is what a receipt path or a command exists for.
 * The gap between them is the whole point: a claim without evidence is the failure mode that keeps
 * producing "done" packets with unwired entries.
 */
struct PacketRecord {
    let code: String
    let claimed: Array<AcceptanceRung>
    let evidenced: Array<AcceptanceRung>
    let productionEntryWired: Bool
    let platformEvidence: Bool

    init(code!: String, claimed!: Array<AcceptanceRung>, evidenced!: Array<AcceptanceRung>,
         productionEntryWired!: Bool, platformEvidence!: Bool) {
        this.code = code
        this.claimed = claimed
        this.evidenced = evidenced
        this.productionEntryWired = productionEntryWired
        this.platformEvidence = platformEvidence
    }
}

/** Why a packet cannot be called complete. Empty means it can. */
func acceptanceDefects(record: PacketRecord): Array<String> {
    let defects = ArrayList<String>()
    for (rung in record.claimed) {
        var found = false
        for (present in record.evidenced) {
            if (present == rung) {
                found = true
                break
            }
        }
        if (!found) {
            defects.add("claims " + rung.label() + " with no evidence path")
        }
    }
    // A green unit test on an isolated primitive does not settle a packet whose production entry
    // is unwired. This is the single rule that would have caught the day's three defects.
    if (!record.productionEntryWired) {
        var tested = false
        for (rung in record.claimed) {
            if (rung == AcceptanceRung.TargetedAndFullTests) {
                tested = true
                break
            }
        }
        if (tested) {
            defects.add("tests claimed while the production entry is not wired")
        }
    }
    // A platform row with no device evidence stays unverified, however green the rest is.
    if (record.platformEvidence) {
        var claimedPlatform = false
        for (rung in record.claimed) {
            if (rung == AcceptanceRung.PlatformReceipt) {
                claimedPlatform = true
                break
            }
        }
        if (!claimedPlatform) {
            defects.add("platform behaviour recorded without a device receipt")
        }
    }
    // Settlement before the receipt would let a broker state stand in for the evidence.
    var settled = false
    var receipt = false
    for (rung in record.claimed) {
        if (rung == AcceptanceRung.BrokerSettlement) {
            settled = true
        }
        if (rung == AcceptanceRung.ReceiverReceipt) {
            receipt = true
        }
    }
    if (settled && !receipt) {
        defects.add("settlement claimed before the receiver receipt exists")
    }
    defects.toArray()
}

/**
 * The executable half of the ladder, as one classification line.
 *
 * Kept to a single stable line because a packet record is compared across runs, the same reason
 * every other receipt in this codebase has one shape.
 */
func acceptanceLine(record: PacketRecord): String {
    let defects = acceptanceDefects(record)
    let verdict = if (defects.isEmpty()) { "complete" } else { "incomplete" }
    var line = "protocol=canghui.acceptance.v1 code=" + record.code +
        " claimed=" + record.claimed.size.toString() +
        " evidenced=" + record.evidenced.size.toString() +
        " production-entry-wired=" + (if (record.productionEntryWired) { "yes" } else { "no" }) +
        " verdict=" + verdict
    if (!defects.isEmpty()) {
        line += " defects=" + defects.size.toString()
    }
    line
}

/** Parses a test-owned packet record: `code=...`, then `claimed=` and `evidenced=` rung lists. */
func parsePacketRecord(text: String): PacketRecord {
    var code = ""
    let claimed = ArrayList<AcceptanceRung>()
    let evidenced = ArrayList<AcceptanceRung>()
    var wired = false
    var platform = false
    for (line in text.split("\n")) {
        let trimmed = line.trimAscii()
        if (trimmed.isEmpty() || trimmed.startsWith("#")) {
            continue
        }
        let separator = trimmed.indexOf("=")
        if (separator.isNone()) {
            throw CuicError("packet record line has no '=': " + trimmed)
        }
        let index = separator.getOrThrow()
        let key = trimmed[0..index]
        let value = trimmed[index + 1..]
        match (key) {
            case "code" => code = value
            case "claimed" => acceptanceAppendRungs(value, claimed)
            case "evidenced" => acceptanceAppendRungs(value, evidenced)
            case "production-entry-wired" => wired = value == "yes"
            case "platform-evidence" => platform = value == "yes"
            case _ => throw CuicError("unknown packet record key '${key}'")
        }
    }
    if (code.isEmpty()) {
        throw CuicError("packet record has no code")
    }
    PacketRecord(code: code, claimed: claimed.toArray(), evidenced: evidenced.toArray(),
        productionEntryWired: wired, platformEvidence: platform)
}

private func acceptanceAppendRungs(value: String, target: ArrayList<AcceptanceRung>): Unit {
    if (value.isEmpty()) {
        return
    }
    for (name in value.split(",")) {
        let trimmed = name.trimAscii()
        if (trimmed.isEmpty()) {
            continue
        }
        match (AcceptanceRung.parse(trimmed)) {
            case Some(rung) => target.add(rung)
            case None => throw CuicError("unknown acceptance rung '${trimmed}'")
        }
    }
}
