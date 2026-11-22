package cuic

import std.collection.ArrayList
import std.fs.{File, Path, exists}

/*
 * CI action allowlist and dry-run plan.
 *
 * The order's sentence that shapes this file: "No action accepts arbitrary shell text from an
 * agent." That is a safety boundary, so it is enforced by a type rather than by a validation pass
 * that a later caller can forget: `CiActionCommand` is a closed enum, and there is no way to put a
 * shell string into an action.
 *
 * The second sentence: "Every action has a dry-run plan." So `plan` executes nothing. It reads the
 * manifest, filters by target, and prints — including what it skipped and why, because an action
 * that silently disappears from a plan teaches an agent that the capability does not exist.
 *
 * Deliberately not here: `ci init`, `ci run`, `ci receipt`. `scripts/ci.sh` (32 steps) and
 * `scripts/ci-receipt.py` already carry those jobs; wrapping them in `cuic` would create two CI
 * definitions that must then be kept in sync.
 */

/** The only commands an action may name. Closed, so an action cannot smuggle shell text. */
enum CiActionCommand {
    | Build
    | UnitTest
    | Probe
    | Event
    | Perf
    | ReleaseExclusion
    | Package

    static func parse(value: String): ?CiActionCommand {
        match (value) {
            case "build" => Some(Build)
            case "unit" => Some(UnitTest)
            case "probe" => Some(Probe)
            case "event" => Some(Event)
            case "perf" => Some(Perf)
            case "release-exclusion" => Some(ReleaseExclusion)
            case "package" => Some(Package)
            case _ => None
        }
    }

    func label(): String {
        match (this) {
            case Build => "build"
            case UnitTest => "unit"
            case Probe => "probe"
            case Event => "event"
            case Perf => "perf"
            case ReleaseExclusion => "release-exclusion"
            case Package => "package"
        }
    }
}

/** Build mode an action declares. A perf number without it cannot be compared. */
enum CiActionMode {
    | Debug
    | Release

    static func parse(value: String): ?CiActionMode {
        match (value) {
            case "debug" => Some(Debug)
            case "release" => Some(Release)
            case _ => None
        }
    }

    func label(): String {
        match (this) {
            case Debug => "debug"
            case Release => "release"
        }
    }
}

/** One declared action. */
struct CiAction {
    let name: String
    let command: CiActionCommand
    let targets: Array<String>
    let mode: CiActionMode
    let inputs: Array<String>
    let outputs: Array<String>

    init(name: String, command: CiActionCommand, targets: Array<String>, mode: CiActionMode,
        inputs: Array<String>, outputs: Array<String>) {
        this.name = name
        this.command = command
        this.targets = targets
        this.mode = mode
        this.inputs = inputs
        this.outputs = outputs
    }

    func supports(target: String): Bool {
        for (value in targets) {
            if (value == target) { return true }
        }
        false
    }

    /** Stable machine-readable form. Field order fixed so two plans can be diffed. */
    func describe(): String {
        "{\"name\":\"${escapeCiText(name)}\",\"command\":\"${command.label()}\"," +
        "\"targets\":[${joinCiList(targets)}],\"mode\":\"${mode.label()}\"," +
        "\"inputs\":[${joinCiList(inputs)}],\"outputs\":[${joinCiList(outputs)}]}"
    }
}

func joinCiList(values: Array<String>): String {
    var out = ""
    var first = true
    for (value in values) {
        if (!first) { out += "," }
        out += "\"" + escapeCiText(value) + "\""
        first = false
    }
    out
}

func escapeCiText(value: String): String {
    var out = ""
    for (ch in value.runes()) {
        let c = ch
        if (c == r'"') { out += "\\\"" }
        else if (c == r'\\') { out += "\\\\" }
        else { out += String(c) }
    }
    out
}

/** A manifest that failed to declare a usable action set. */
class CiManifestError <: Exception {
    CiManifestError(message: String) {
        super(message)
    }
}

/**
 * Parses the `[[ci.action]]` block from a manifest.
 *
 * Deliberately not a general TOML parser: it reads the one array-of-tables the order specifies and
 * rejects any key it does not know, so a typo in an action name fails loudly instead of producing
 * an action with a silently empty field.
 */
func parseCiActions(text: String): Array<CiAction> {
    let actions = ArrayList<CiAction>()
    var inAction = false
    var name = ""
    var command: ?CiActionCommand = None
    var targets = ArrayList<String>()
    var mode: ?CiActionMode = None
    var inputs = ArrayList<String>()
    var outputs = ArrayList<String>()
    var namesSeen = ArrayList<String>()

    func flush(): Unit {
        if (!inAction) { return }
        if (name.isEmpty()) {
            throw CiManifestError("ci.action has no name")
        }
        let resolvedCommand = match (command) {
            case Some(value) => value
            case None => throw CiManifestError("ci.action '${name}' has no command")
        }
        let resolvedMode = match (mode) {
            case Some(value) => value
            case None => CiActionMode.Debug
        }
        let action = CiAction(name, resolvedCommand, targets.toArray(), resolvedMode,
            inputs.toArray(), outputs.toArray())
        if (namesSeen.contains(name)) {
            throw CiManifestError("duplicate ci.action name '${name}'")
        }
        namesSeen.add(name)
        actions.add(action)
    }

    for (rawLine in text.split("\n")) {
        let line = rawLine.trimAscii()
        if (line.isEmpty() || line.startsWith("#")) { continue }
        if (line == "[[ci.action]]") {
            flush()
            inAction = true
            name = ""
            command = None
            targets = ArrayList<String>()
            mode = None
            inputs = ArrayList<String>()
            outputs = ArrayList<String>()
            continue
        }
        if (line.startsWith("[")) {
            // Any other table ends the action block.
            flush()
            inAction = false
            continue
        }
        if (!inAction) { continue }
        let parts = line.split("=", 2)
        if (parts.size != 2) {
            throw CiManifestError("ci.action line is not key=value: '${line}'")
        }
        let k = parts[0].trimAscii()
        let v = stripCiQuotes(parts[1].trimAscii())
        if (k == "name") { name = v }
        else if (k == "command") {
                    command = match (CiActionCommand.parse(v)) {
                        case Some(parsed) => Some(parsed)
                        case None => throw CiManifestError("ci.action '${name}' has unknown command '${v}'")
                    }
        } else if (k == "mode") {
                    mode = match (CiActionMode.parse(v)) {
                        case Some(parsed) => Some(parsed)
                        case None => throw CiManifestError("ci.action '${name}' has unknown mode '${v}'")
                    }
        } else if (k == "targets") {
                    targets = parseCiStringArray(v)
        } else if (k == "inputs") {
                    inputs = parseCiStringArray(v)
        } else if (k == "outputs") {
                    outputs = parseCiStringArray(v)
        } else {
            throw CiManifestError("ci.action '${name}' has unknown key '${k}'")
        }
    }
    flush()
    actions.toArray()
}

func stripCiQuotes(value: String): String {
    var out = value
    if (out.startsWith("\"")) { out = out[1..] }
    if (out.endsWith("\"")) { out = out[..out.size - 1] }
    out
}

func parseCiStringArray(value: String): ArrayList<String> {
    let out = ArrayList<String>()
    var body = value.trimAscii()
    if (body.startsWith("[")) { body = body[1..] }
    if (body.endsWith("]")) { body = body[..body.size - 1] }
    for (part in body.split(",")) {
        let trimmed = stripCiQuotes(part.trimAscii())
        if (!trimmed.isEmpty()) { out.add(trimmed) }
    }
    out
}

/** One entry of a plan. */
struct CiPlanStep {
    let action: CiAction
    let included: Bool
    let reason: String

    init(action: CiAction, included: Bool, reason: String) {
        this.action = action
        this.included = included
        this.reason = reason
    }
}

/**
 * Builds a plan for one target.
 *
 * An action whose targets do not include the requested one is listed as `skipped` with a reason
 * rather than dropped: a plan that silently omits a capability teaches the caller it does not
 * exist.
 */
func planCiActions(actions: Array<CiAction>, target: String): Array<CiPlanStep> {
    let steps = ArrayList<CiPlanStep>()
    for (action in actions) {
        if (action.supports(target)) {
            steps.add(CiPlanStep(action, true, ""))
        } else {
            steps.add(CiPlanStep(action, false, "does not target ${target}"))
        }
    }
    steps.toArray()
}

/** Stable JSON for the whole plan. `dry_run` is always true: a plan executes nothing. */
func describeCiPlan(steps: Array<CiPlanStep>, target: String): String {
    var out = "{\"protocol\":\"canghui.ci.plan.v1\",\"target\":\"${escapeCiText(target)}\"," +
        "\"dry_run\":true,\"steps\":["
    var first = true
    for (step in steps) {
        if (!first) { out += "," }
        out += "{\"included\":${if (step.included) { "true" } else { "false" }}," +
            "\"reason\":\"${escapeCiText(step.reason)}\",\"action\":${step.action.describe()}}"
        first = false
    }
    out + "]}"
}

/** `cuic ci plan --target <t> [--json]`. Reads `canghui.toml`; never executes an action. */
func ciCommand(args: Array<String>, start: Int64): Int64 {
    if (start >= args.size || args[start] != "plan") {
        println("usage: cuic ci plan --target <platform> [--json]")
        return 0
    }
    let request = try {
        parseTargetOption(args[start + 1..])
    } catch (error: CuicError) {
        println("error: " + error.message)
        return 1
    }
    let target = match (request.target) {
        case Some(value) => value
        case None =>
            println("error: 'ci plan' requires --target <platform>")
            return 1
    }
    let manifest = joinPath(currentDirectory(), "canghui.toml")
    if (!exists(Path(manifest))) {
        println("error: no canghui.toml in the current directory")
        return 1
    }
    let text = String.fromUtf8(File.readFrom(manifest))
    let actions = try {
        parseCiActions(text)
    } catch (error: CiManifestError) {
        println("error: " + error.message)
        return 1
    }
    let steps = planCiActions(actions, target)
    println(describeCiPlan(steps, target))
    0
}
