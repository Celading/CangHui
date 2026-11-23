package cuic

import std.collection.{ArrayList, HashMap}
import std.convert.*
import std.fs.{Directory, File, Path, exists, removeIfExists}

/*
 * `cuic perf`: the control surface for a GuardKit Perf session.
 *
 * What this is NOT: a sampler. cuic is a zero-dependency package — it cannot link the framework,
 * and it must not invent a sample format that would then have to be kept in step with
 * `guard_kit_perf.cj`. Samples come from the process being measured; this command owns the
 * lifecycle (start / snapshot / stop), the overlay query, and the receipt.
 *
 * The consequence is the same rule the framework side already follows: every metric this command
 * did not receive from a host is `unverified`, never zero. A snapshot that printed `avg_ns=0` for
 * a metric nobody measured would look exactly like a very fast frame.
 *
 * State is one file per platform under `<home>/perf/<target>.state`. Keyed by target on purpose:
 * a session for macOS and a session for iOS are different measurements, and one overwriting the
 * other is how a receipt ends up citing the wrong platform's numbers.
 */

@When[debug]
/** The five things a perf session can be asked to do. */
enum PerfAction {
    | Start
    | Snapshot
    | Stop
    | Overlay
    | Status
}

@When[debug]
func parsePerfAction(value: String): ?PerfAction {
    match (value) {
        case "start" => Some(PerfAction.Start)
        case "snapshot" => Some(PerfAction.Snapshot)
        case "stop" => Some(PerfAction.Stop)
        case "overlay" => Some(PerfAction.Overlay)
        case "status" => Some(PerfAction.Status)
        case _ => None
    }
}

@When[debug]
func perfActionLabel(action: PerfAction): String {
    match (action) {
        case Start => "start"
        case Snapshot => "snapshot"
        case Stop => "stop"
        case Overlay => "overlay"
        case Status => "status"
    }
}

@When[debug]
/** The overlay's own on/off switch, kept in the session so `stop` clears it too. */
enum PerfOverlay {
    | On
    | Off

    func label(): String {
        match (this) {
            case On => "on"
            case Off => "off"
        }
    }
}

@When[debug]
/**
 * One session's persisted facts.
 *
 * `samples` is empty for every session this command can start. That is not an omission: nothing
 * has measured anything yet, and an empty list is more honest than a placeholder row.
 */
struct PerfState {
    let target: String
    let revision: String
    let recorded: Int64
    let overlay: PerfOverlay
    let samples: Array<Int64>

    init(target: String, revision: String, recorded: Int64, overlay: PerfOverlay,
         samples: Array<Int64>) {
        this.target = target
        this.revision = revision
        this.recorded = recorded
        this.overlay = overlay
        this.samples = samples
    }
}

@When[debug]
func perfStatePath(home: String, target: String): String {
    home + "/perf/" + target + ".state"
}

@When[debug]
/**
 * Reads a session, or `None` when there is none for this target.
 *
 * A file that exists but cannot be understood is an error, not an empty session: silently
 * treating a corrupt state file as "no session" would let a later `start` overwrite evidence.
 */
func perfReadState(home: String, target: String): ?PerfState {
    let path = perfStatePath(home, target)
    if (!exists(path)) {
        return None
    }
    let text = String.fromUtf8(File.readFrom(path))
    var revision = ""
    var recorded: Int64 = 0
    var overlay = PerfOverlay.Off
    var found = false
    for (line in text.split("\n")) {
        let trimmed = line.trimAscii()
        if (trimmed.isEmpty()) {
            continue
        }
        let separator = trimmed.indexOf("=")
        if (separator.isNone()) {
            throw CuicError("perf state for '${target}' is unreadable")
        }
        let index = separator.getOrThrow()
        let key = trimmed[0..index]
        let value = trimmed[index + 1..]
        match (key) {
            case "target" =>
                if (value != target) {
                    throw CuicError("perf state for '${target}' names '${value}'")
                }
                found = true
            case "revision" => revision = value
            case "recorded" => recorded = Int64.parse(value)
            case "overlay" => overlay = if (value == "on") { PerfOverlay.On } else { PerfOverlay.Off }
            case "sample" =>
                // A recorded sample is a duration in nanoseconds. It is stored even though this
                // command never produces one, so a host that appends stays readable.
                recorded += 1
                let _ = Int64.parse(value)
            case _ => ()
        }
    }
    if (!found) {
        throw CuicError("perf state for '${target}' has no target line")
    }
    Some(PerfState(target, revision, recorded, overlay, Array<Int64>()))
}

@When[debug]
func perfWriteState(home: String, state: PerfState): Unit {
    let path = perfStatePath(home, state.target)
    let parent = home + "/perf"
    if (!exists(parent)) {
        Directory.create(Path(parent), recursive: true)
    }
    var text = "target=" + state.target + "\n"
    text += "revision=" + state.revision + "\n"
    text += "recorded=" + state.recorded.toString() + "\n"
    text += "overlay=" + state.overlay.label() + "\n"
    File.writeTo(path, text.toArray())
}

@When[debug]
/**
 * Starts a session.
 *
 * A second start for the same target fails rather than resetting: the samples the first run
 * collected are the evidence, and a restart that quietly discarded them would make the receipt
 * describe a run nobody performed.
 */
func perfStart(home: String, target: String, revision: String): Unit {
    if (perfReadState(home, target).isSome()) {
        throw CuicError("a perf session for '${target}' is already running; stop it first")
    }
    perfWriteState(home, PerfState(target, revision, 0, PerfOverlay.Off, Array<Int64>()))
}

@When[debug]
func perfStop(home: String, target: String): Unit {
    if (perfReadState(home, target).isNone()) {
        throw CuicError("no perf session for '${target}'")
    }
    removeIfExists(Path(perfStatePath(home, target)))
}

@When[debug]
private func perfRequireState(home: String, target: String, operation: String): PerfState {
    match (perfReadState(home, target)) {
        case Some(state) => state
        case None => throw CuicError("${operation} needs a running perf session for '${target}'")
    }
}

@When[debug]
func perfOverlayOn(home: String, target: String): Unit {
    let state = perfRequireState(home, target, "perf overlay on")
    perfWriteState(home, PerfState(state.target, state.revision, state.recorded,
        PerfOverlay.On, state.samples))
}

@When[debug]
func perfOverlayOff(home: String, target: String): Unit {
    let state = perfRequireState(home, target, "perf overlay off")
    perfWriteState(home, PerfState(state.target, state.revision, state.recorded,
        PerfOverlay.Off, state.samples))
}

@When[debug]
func perfOverlayStatus(home: String, target: String): String {
    perfRequireState(home, target, "perf overlay status").overlay.label()
}

@When[debug]
/** Parses a sample budget. Negative or non-numeric input is refused rather than clamped to zero. */
func parsePerfBudget(value: String): ?Int64 {
    if (value.isEmpty()) {
        return None
    }
    try {
        let parsed = Int64.parse(value)
        if (parsed < 0) {
            return None
        }
        Some(parsed)
    } catch (_: Exception) {
        None
    }
}

@When[debug]
/**
 * The receipt line for one snapshot.
 *
 * Fixed field order and no free text, because two snapshots that print differently cannot be
 * compared. `state=stopped` rather than an empty table: a caller reading a stopped session must
 * not mistake the absence of samples for a run that measured nothing.
 *
 * The revision is whatever the session recorded. No host path is included; cuic output is public
 * surface and a home directory in it would leak one.
 */
func perfSnapshotLine(state: ?PerfState, target: String): String {
    match (state) {
        case None =>
            "protocol=canghui.perf.session.v1 state=stopped target=" + target +
            " mode=debug recorded=0 dropped=0 overlay=off"
        case Some(session) =>
            "protocol=canghui.perf.session.v1 state=running target=" + target +
            " mode=debug revision=" + session.revision +
            " recorded=" + session.recorded.toString() +
            " dropped=0 overlay=" + session.overlay.label() +
            " metrics=unverified"
    }
}

@When[debug]
/** Resolves `--target`, which is required here: a perf number with no platform is not evidence. */
func perfTargetOf(args: Array<String>): ?String {
    // Takes the option tail directly. Slicing here would skip an argument the caller already
    // removed, and an empty tail then indexes past the end.
    let parsed = parseTargetOption(args)
    for (leftover in parsed.rest) {
        throw CuicError("unknown perf option '${leftover}'")
    }
    parsed.target
}

@When[debug]
/**
 * `cuic perf <action> --target <platform> [--home <root>] [--revision <r>] [--budget <n>]`.
 *
 * Every option is extracted once, up front, and only then is the remainder rejected. Extracting
 * `--target` and validating the tail inside the same helper made `--revision` and a trailing
 * `overlay on` look like unknown options the moment they were legal — the options were consumed
 * by the helper before the loop that understood them ran.
 *
 * The `--home` option exists so a CI lane can point at a disposable root; without it the state
 * lives under the same `CUIC_HOME` the rest of the provisioning surface uses.
 */
func perfCommand(args: Array<String>, start: Int64): Int64 {
    requireDebugChannelBuild("cuic perf")
    if (args.size <= start) {
        throw CuicError("perf needs an action: start, snapshot, stop, overlay or status")
    }
    let actionText = args[start]
    let action = match (parsePerfAction(actionText)) {
        case Some(value) => value
        case None => throw CuicError("unknown perf action '${actionText}'")
    }

    var home: ?String = None
    var revision = ""
    var budget: Int64 = 0
    var targetValue: ?String = None
    let positional = ArrayList<String>()
    var index: Int64 = start + 1
    while (index < args.size) {
        let current = args[index]
        if (current == "--home" || current == "--revision" || current == "--budget"
            || current == "--target") {
            if (index + 1 >= args.size) {
                throw CuicError(current + " needs a value")
            }
            let value = args[index + 1]
            if (current == "--home") {
                home = Some(value)
            } else if (current == "--revision") {
                revision = value
            } else if (current == "--budget") {
                budget = match (parsePerfBudget(value)) {
                    case Some(parsed) => parsed
                    case None => throw CuicError("invalid perf budget '${value}'")
                }
            } else {
                if (targetValue.isSome()) {
                    throw CuicError("--target given more than once")
                }
                targetValue = normalizePerfTarget(value)
            }
            index += 2
            continue
        }
        if (current.startsWith("--home=")) {
            home = Some(current[7..])
            index += 1
            continue
        }
        if (current.startsWith("--revision=")) {
            revision = current[11..]
            index += 1
            continue
        }
        if (current.startsWith("--budget=")) {
            let value = current[9..]
            budget = match (parsePerfBudget(value)) {
                case Some(parsed) => parsed
                case None => throw CuicError("invalid perf budget '${value}'")
            }
            index += 1
            continue
        }
        if (current.startsWith("--target=")) {
            if (targetValue.isSome()) {
                throw CuicError("--target given more than once")
            }
            targetValue = normalizePerfTarget(current[9..])
            index += 1
            continue
        }
        if (current.startsWith("--")) {
            throw CuicError("unknown perf option '${current}'")
        }
        positional.add(current)
        index += 1
    }

    let root = match (home) {
        case Some(value) => value
        case None => provisionRootPath()
    }
    let target = match (targetValue) {
        case Some(value) => value
        case None => throw CuicError("perf ${perfActionLabel(action)} requires --target <platform>")
    }

    match (action) {
        case Start =>
            if (!positional.isEmpty()) {
                throw CuicError("perf start takes no operand, got '${positional[0]}'")
            }
            perfStart(root, target, revision)
            println("perf: started target=${target} budget=${budget} state=${root}/perf/${target}.state")
            0
        case Stop =>
            if (!positional.isEmpty()) {
                throw CuicError("perf stop takes no operand, got '${positional[0]}'")
            }
            perfStop(root, target)
            println("perf: stopped target=${target}")
            0
        case Snapshot =>
            if (!positional.isEmpty()) {
                throw CuicError("perf snapshot takes no operand, got '${positional[0]}'")
            }
            println(perfSnapshotLine(perfReadState(root, target), target))
            0
        case Status =>
            if (!positional.isEmpty()) {
                throw CuicError("perf status takes no operand, got '${positional[0]}'")
            }
            println(perfSnapshotLine(perfReadState(root, target), target))
            0
        case Overlay =>
            if (positional.isEmpty()) {
                throw CuicError("perf overlay needs on, off or status")
            }
            if (positional.size > 1) {
                throw CuicError("perf overlay takes one operand, got '${positional[0]}' and '${positional[1]}'")
            }
            let operand = positional[0]
            match (operand) {
                case "on" =>
                    perfOverlayOn(root, target)
                    println("perf: overlay=on target=${target}")
                case "off" =>
                    perfOverlayOff(root, target)
                    println("perf: overlay=off target=${target}")
                case "status" => println("overlay=" + perfOverlayStatus(root, target))
                case _ => throw CuicError("perf overlay takes on, off or status, not '${operand}'")
            }
            0
    }
}

@When[debug]
/**
 * Normalises a perf target and refuses an unknown one.
 *
 * Same vocabulary as every other `--target` site, but not the same absence rule: a perf receipt
 * with no platform cannot be compared with any other, so there is no host default here.
 */
func normalizePerfTarget(value: String): String {
    // The parser already refuses an unknown platform with the full alias list; letting it speak
    // keeps one error message for one vocabulary. Returning `None` here would mean the parser had
    // accepted the spelling and produced nothing, which it does not do.
    match (parseTargetOption(["--target", value]).target) {
        case Some(parsed) => parsed
        case None => throw CuicError("perf requires a target")
    }
}
