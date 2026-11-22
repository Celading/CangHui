package chui.diagnostic

import std.collection.ArrayList

/**
 * Event families recorded by GuardKit.
 *
 * The names are stable on purpose: a debug receipt is only useful when a later
 * build can be compared against it.
 */
public enum GuardKitKind {
    | Build
    | Host
    | Window
    | Surface
    | Lifecycle
    | Frame
    | Resource
    | Cache
    | Decoder
    | Error
    | Close
    /** Performance sampling. Appended, not inserted: kind names go into receipts. */
    | Perf
}

internal func guardKitKindName(kind: GuardKitKind): String {
    match (kind) {
        case GuardKitKind.Build => "build"
        case GuardKitKind.Host => "host"
        case GuardKitKind.Window => "window"
        case GuardKitKind.Surface => "surface"
        case GuardKitKind.Lifecycle => "lifecycle"
        case GuardKitKind.Frame => "frame"
        case GuardKitKind.Resource => "resource"
        case GuardKitKind.Cache => "cache"
        case GuardKitKind.Decoder => "decoder"
        case GuardKitKind.Error => "error"
        case GuardKitKind.Close => "close"
        case GuardKitKind.Perf => "perf"
    }
}

public struct GuardKitCounters {
    public let recorded: Int64
    public let dropped: Int64
    public let bytes: Int64
    public let capacity: Int64

    public init(recorded: Int64, dropped: Int64, bytes: Int64, capacity: Int64) {
        this.recorded = recorded
        this.dropped = dropped
        this.bytes = bytes
        this.capacity = capacity
    }
}

internal class GuardKitEntry {
    let sequence: Int64
    let kind: String
    let name: String
    let code: Int64
    let detail: String
    let correlation: String
    let bytes: Int64

    init(sequence: Int64, kind: String, name: String, code: Int64, detail: String,
        correlation: String, bytes: Int64) {
        this.sequence = sequence
        this.kind = kind
        this.name = name
        this.code = code
        this.detail = detail
        this.correlation = correlation
        this.bytes = bytes
    }
}

/**
 * Bounded in-memory diagnostic log for development builds only.
 *
 * This is instrumentation, not a transport: it owns no socket, listener, file or
 * subprocess, and it never accepts commands. Every value is redacted and cut to
 * the per-event limit before it is stored, and the ring drops the oldest entries
 * once the event or byte budget is reached.
 */
@When[debug]
public class GuardKit {
    private let entries = ArrayList<GuardKitEntry>()
    private var capacity: Int64 = 256
    private var byteBudget: Int64 = 65536
    private var recorded: Int64 = 0
    private var dropped: Int64 = 0
    private var bytes: Int64 = 0
    private var sequence: Int64 = 0
    private var enabled = false

    public func enabledState(): Bool { enabled }

    public func enable(maxEvents!: Int64 = 256, maxBytes!: Int64 = 65536): Unit {
        if (maxEvents < 1 || maxEvents > 4096) {
            throw IllegalArgumentException("GuardKit maxEvents must stay within 1..4096")
        }
        if (maxBytes < 1024 || maxBytes > 1048576) {
            throw IllegalArgumentException("GuardKit maxBytes must stay within 1024..1048576")
        }
        capacity = maxEvents
        byteBudget = maxBytes
        // Enabling starts a new receipt: counters and sequence restart with it.
        entries.clear()
        recorded = 0
        dropped = 0
        bytes = 0
        sequence = 0
        enabled = true
    }

    public func disable(): Unit {
        enabled = false
        clear()
    }

    public func clear(): Unit {
        entries.clear()
        bytes = 0
    }

    public func counters(): GuardKitCounters {
        GuardKitCounters(recorded, dropped, bytes, capacity)
    }

    public func record(kind: GuardKitKind, name: String, code!: Int64 = 0,
        detail!: String = "", correlation!: String = ""): Unit {
        if (!enabled) { return }
        let safeName = guardKitSafeLabel(name, 64)
        if (safeName.isEmpty()) { return }
        let safeDetail = guardKitRedact(detail, 120)
        let safeCorrelation = guardKitSafeLabel(correlation, 64)
        let stored = safeName.size + safeDetail.size + safeCorrelation.size + 48
        sequence += 1
        recorded += 1
        while (!entries.isEmpty() && (entries.size >= capacity || bytes + stored > byteBudget)) {
            let evicted = entries.remove(at: 0)
            bytes -= evicted.bytes
            dropped += 1
        }
        if (stored > byteBudget) {
            dropped += 1
            return
        }
        entries.add(GuardKitEntry(sequence, guardKitKindName(kind), safeName, code, safeDetail,
            safeCorrelation, stored))
        bytes += stored
    }

    public func snapshotJson(): String {
        let counters = this.counters()
        var out = "{\"protocol\":\"canghui.guard-kit.v0\",\"enabled\":${enabled}," +
            "\"counters\":{\"recorded\":${counters.recorded},\"dropped\":${counters.dropped}," +
            "\"bytes\":${counters.bytes},\"capacity\":${counters.capacity}},\"events\":["
        for (i in 0..entries.size) {
            if (i > 0) { out += "," }
            let entry = entries[i]
            out += "{\"seq\":${entry.sequence},\"kind\":\"${entry.kind}\",\"name\":\"" +
                guardKitEscape(entry.name) + "\",\"code\":${entry.code},\"detail\":\"" +
                guardKitEscape(entry.detail) + "\",\"correlation\":\"" +
                guardKitEscape(entry.correlation) + "\"}"
        }
        out + "]}"
    }
}

@When[debug]
internal let guardKitInstance = GuardKit()

@When[debug]
public func guardKitEnabled(): Bool { guardKitInstance.enabledState() }

@When[debug]
public func enableGuardKit(maxEvents!: Int64 = 256, maxBytes!: Int64 = 65536): Unit {
    guardKitInstance.enable(maxEvents: maxEvents, maxBytes: maxBytes)
}

@When[debug]
public func disableGuardKit(): Unit { guardKitInstance.disable() }

@When[debug]
public func clearGuardKit(): Unit { guardKitInstance.clear() }

@When[debug]
public func guardKitCounters(): GuardKitCounters { guardKitInstance.counters() }

@When[debug]
public func guardKitSnapshotJson(): String { guardKitInstance.snapshotJson() }

@When[debug]
public func recordGuardKitEvent(kind: GuardKitKind, name: String, code!: Int64 = 0,
    detail!: String = "", correlation!: String = ""): Unit {
    guardKitInstance.record(kind, name, code: code, detail: detail, correlation: correlation)
}
