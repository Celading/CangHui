package cuic

import std.collection.ArrayList

/*
 * One `--target` parser for the whole tool, and a declaration of which commands care about targets.
 *
 * Before this file each subcommand that accepted `--target` did its own `while` loop, and the ones
 * that did not accepted it silently or rejected it as an unknown option depending on how they were
 * written. The result was a platform name that meant different things in different places:
 * `normalizePlatform` knows `mac`/`darwin`/`ohos`, but a command that compared the raw string
 * happily accepted `IOS` and then matched nothing.
 *
 * What this file does NOT do: retrofit `--target` onto the thirty subcommands. Most of them do not
 * distinguish targets at all, and making them accept an option they ignore is a behaviour change in
 * the wrong direction — a caller would believe the invocation was target-aware.
 */

/** Platforms the tool knows how to name. One list, so "known" cannot drift per command. */
let KNOWN_TARGETS: Array<String> = ["macos", "ios", "android", "harmony", "linux", "windows"]

/**
 * Normalises a target name, accepting the spellings people actually type.
 *
 * `ios` used to be absent from the alias table, so an iOS build passed `--target ios` and the
 * platform silently matched nothing. iOS is a proven platform for this framework; leaving it out of
 * the vocabulary was the bug.
 */
func normalizeTarget(value: String): String {
    let lowered = value.toAsciiLower()
    if (lowered == "mac" || lowered == "macos" || lowered == "darwin" || lowered == "osx") {
        return "macos"
    }
    if (lowered == "ios" || lowered == "ipados") { return "ios" }
    if (lowered == "win" || lowered == "windows" || lowered == "win32") { return "windows" }
    if (lowered == "linux" || lowered == "android") { return lowered }
    if (lowered == "harmony" || lowered == "ohos" || lowered == "harmonyos") { return "harmony" }
    throw CuicError("unknown target '${value}'; expected one of ${knownTargetsJoined()}")
}

func knownTargetsJoined(): String {
    var out = ""
    var first = true
    for (target in KNOWN_TARGETS) {
        if (!first) { out += ", " }
        out += target
        first = false
    }
    out
}

/** A parsed `--target`: what was asked for, and the arguments left over. */
struct TargetRequest {
    let target: ?String
    let rest: Array<String>

    init(target: ?String, rest: Array<String>) {
        this.target = target
        this.rest = rest
    }

    func hasTarget(): Bool { target.isSome() }

    func resolvedOr(defaultValue: String): String {
        match (target) {
            case Some(value) => value
            case None => defaultValue
        }
    }
}

/**
 * Extracts `--target <platform>` and `--target=<platform>` from an argument list.
 *
 * Both spellings are accepted and produce the same result: two spellings that behave differently is
 * how a script works locally and fails in CI. A missing value is an error rather than an empty
 * string, because an empty platform matches nothing and would look like "no payload installed".
 *
 * Unknown arguments are left in `rest` for the caller: this function extracts one option, it does
 * not own the whole command line.
 */
func parseTargetOption(args: Array<String>): TargetRequest {
    var target: ?String = None
    let rest = ArrayList<String>()
    var i = 0
    while (i < args.size) {
        let value = args[i]
        if (value == "--target") {
            if (i + 1 >= args.size) {
                throw CuicError("--target requires a platform")
            }
            let parsed = normalizeTarget(args[i + 1])
            if (target.isSome()) {
                throw CuicError("--target given more than once")
            }
            target = Some(parsed)
            i += 2
            continue
        }
        if (value.startsWith("--target=")) {
            let raw = value["--target=".size..]
            if (raw.isEmpty()) {
                throw CuicError("--target requires a platform")
            }
            let parsed = normalizeTarget(raw)
            if (target.isSome()) {
                throw CuicError("--target given more than once")
            }
            target = Some(parsed)
            i += 1
            continue
        }
        rest.add(value)
        i += 1
    }
    TargetRequest(target, rest.toArray())
}

/** Which targets a command distinguishes, and whether it insists on one. */
struct CommandTargetCapability {
    let command: String
    let targets: Array<String>
    let targetRequired: Bool

    init(command: String, targets: Array<String>, targetRequired: Bool) {
        this.command = command
        this.targets = targets
        this.targetRequired = targetRequired
    }

    func distinguishesTargets(): Bool { !targets.isEmpty() }

    func supports(target: String): Bool {
        for (value in targets) {
            if (value == target) { return true }
        }
        false
    }

    func describe(): String {
        if (!distinguishesTargets()) {
            return "${command}: target-agnostic"
        }
        var out = "${command}: "
        var first = true
        for (value in targets) {
            if (!first) { out += "," }
            out += value
            first = false
        }
        out + (if (targetRequired) { " (required)" } else { " (optional)" })
    }
}

/**
 * Declares, per command, whether it distinguishes targets.
 *
 * A command absent from this table is target-agnostic. That is deliberate: most commands build or
 * inspect something whose target is implied, and pretending they take a target would be a claim
 * about their behaviour.
 */
func cuicTargetCapability(command: String): CommandTargetCapability {
    match (command) {
        case "dev" => CommandTargetCapability("dev", ["macos", "ios", "android", "harmony", "linux", "windows"], true)
        case "toolchain" => CommandTargetCapability("toolchain", ["macos", "ios", "android", "harmony", "linux", "windows"], false)
        case "sdk" => CommandTargetCapability("sdk", ["macos", "ios", "android", "harmony", "linux", "windows"], false)
        case "package" => CommandTargetCapability("package", ["macos", "android", "harmony"], true)
        case "device" => CommandTargetCapability("device", ["ios", "android", "harmony"], false)
        case _ => CommandTargetCapability(command, Array<String>(), false)
    }
}

/**
 * Validates a `--target` against a command's declaration.
 *
 * Passing a target to a command that does not distinguish targets is an error here, not a silent
 * ignore. Silently ignoring it is how a caller concludes the tool respected a target it never
 * looked at.
 */
func validateTargetForCommand(command: String, request: TargetRequest): ?String {
    let capability = cuicTargetCapability(command)
    let requested = request.target
    if (!capability.distinguishesTargets()) {
        if (requested.isSome()) {
            throw CuicError("'${command}' does not take --target; it does not distinguish targets")
        }
        return None
    }
    match (requested) {
        case Some(value) =>
            if (!capability.supports(value)) {
                throw CuicError("'${command}' does not support target '${value}'")
            }
            Some(value)
        case None =>
            if (capability.targetRequired) {
                throw CuicError("'${command}' requires --target <platform>")
            }
            None
    }
}

/** `cuic target` — prints the vocabulary and which commands distinguish targets. */
func targetCommand(args: Array<String>, start: Int64): Int64 {
    let commands = ["dev", "toolchain", "sdk", "package", "device"]
    for (command in commands) {
        println("  " + cuicTargetCapability(command).describe())
    }
    println("targets: " + knownTargetsJoined())
    0
}
