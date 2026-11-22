package cuic

import std.collection.ArrayList
import std.fs.{Directory, FileInfo, Path, exists}
import std.process.executeWithOutput

/*
 * Development session: what a build actually changed.
 *
 * The order that asks for this lists four levels — incremental build, fast restart, state restore,
 * experimental hot scene — and then adds the sentence that matters most:
 *
 *   `cuic dev` must not claim hot reload when only incremental compilation occurred.
 *
 * So this file is mostly an attribution vocabulary. `cjpm build -i` is the build primitive; it
 * already exists and does the work. What did not exist is any way to say honestly what a build
 * changed, and the previous state of the art was a command that printed nothing and a reader who
 * assumed success.
 *
 * Levels 2–4 are deliberately absent. Fast restart needs a device the framework cannot restart,
 * state restore needs a versioned snapshot format that does not exist, and hot scene needs a module
 * ABI. Claiming any of them at this stage would be the exact overclaim the order warns against.
 */

/** What a dev build changed. Closed vocabulary: an unnamed change cannot be reported. */
enum DevChangeKind {
    /** Nothing moved. A rebuild that produced identical bytes is not progress. */
    | Unchanged
    /** Sources recompiled; the artifact changed as a result. */
    | SourceRecompiled
    /** Compilation outputs were reused; only the link changed. */
    | Relinked
    /** No previous artifact existed, so the host was built from scratch. */
    | HostRebuilt
    /** A package-level artifact outside the host changed. */
    | PackageRebuilt
    /** The host process had to be restarted. Never reported by a build. */
    | FullRestart
}

func devChangeKindName(kind: DevChangeKind): String {
    match (kind) {
        case Unchanged => "nothing"
        case SourceRecompiled => "source_recompiled"
        case Relinked => "relinked"
        case HostRebuilt => "host_rebuilt"
        case PackageRebuilt => "package_rebuilt"
        case FullRestart => "full_restart"
    }
}

/**
 * Hot reload is not implemented, and this says so in code.
 *
 * A downstream that wants to print "hot reload" has to consult this first. Returning `false` is the
 * whole point: incremental compilation is not hot reload, and conflating them makes a developer
 * trust a state migration that never happened.
 */
func hotReloadSupported(): Bool { false }

/** A fingerprint of one artifact or source tree. */
struct DevFingerprint {
    let exists: Bool
    let bytes: Int64
    let modifiedMillis: Int64

    init(exists: Bool, bytes: Int64, modifiedMillis: Int64) {
        this.exists = exists
        this.bytes = bytes
        this.modifiedMillis = modifiedMillis
    }

    static func missing(): DevFingerprint { DevFingerprint(false, 0, 0) }

    func sameAs(other: DevFingerprint): Bool {
        exists == other.exists && bytes == other.bytes && modifiedMillis == other.modifiedMillis
    }

    func describe(): String {
        if (!exists) { return "absent" }
        "bytes=${bytes} mtime=${modifiedMillis}"
    }
}

/**
 * Classifies what a build changed from before/after fingerprints.
 *
 * Pure, so the attribution can be tested without running a build. That matters: the interesting
 * cases (nothing changed, only the link changed) are hard to produce on demand and trivial to
 * describe.
 */
func classifyDevChange(
    sourceBefore: DevFingerprint,
    sourceAfter: DevFingerprint,
    artifactBefore: DevFingerprint,
    artifactAfter: DevFingerprint
): DevChangeKind {
    // First build: there was no artifact to reuse.
    if (!artifactBefore.exists && artifactAfter.exists) {
        return DevChangeKind.HostRebuilt
    }
    let artifactMoved = !artifactBefore.sameAs(artifactAfter)
    if (!artifactMoved) {
        return DevChangeKind.Unchanged
    }
    if (!sourceBefore.sameAs(sourceAfter)) {
        return DevChangeKind.SourceRecompiled
    }
    // The artifact changed while the sources did not: incremental compilation reused its outputs
    // and only the link step did work.
    DevChangeKind.Relinked
}

/** One dev operation's outcome. */
struct DevReport {
    let action: String
    let target: String
    let change: DevChangeKind
    let supported: Bool
    let detail: String

    init(action: String, target: String, change: DevChangeKind, supported: Bool, detail: String) {
        this.action = action
        this.target = target
        this.change = change
        this.supported = supported
        this.detail = detail
    }

    /**
     * Stable machine-readable line. Names the change.
     *
     * It does not carry a `hot_reload` field at all: a field named after an unimplemented feature
     * invites a reader to believe the feature exists and is merely off. `hotReloadSupported()`
     * answers that question in code, and its value stays false.
     */
    func describe(): String {
        "protocol=canghui.dev.session.v1 action=${action} target=${target}" +
        " change=${devChangeKindName(change)}" +
        " supported=${if (supported) { "yes" } else { "no" }}" +
        (if (detail.isEmpty()) { "" } else { " detail=${detail}" })
    }
}

/** Actions the dev subcommand accepts. */
let DEV_ACTIONS: Array<String> = ["start", "build", "restart", "restore", "replay"]

/**
 * Whether this action is implemented at this stage.
 *
 * Only `build`. The other four exist as accepted names and report `unsupported` — an accepted name
 * that silently does nothing is worse than a refusal, because the caller believes something
 * restarted.
 */
func devActionSupported(action: String): Bool {
    action == "build"
}

/** Builds a report for an action that exists in the vocabulary but is not implemented yet. */
func unsupportedDevReport(action: String, target: String): DevReport {
    let detail = if (action == "restart") {
        "no host process to restart; the host-side runner belongs to HarmonyHap"
    } else if (action == "restore") {
        "no versioned state snapshot format exists yet"
    } else if (action == "replay") {
        "replay needs a host that can accept a script; not implemented"
    } else {
        "incremental build is the only implemented level"
    }
    DevReport(action, target, DevChangeKind.Unchanged, false, detail)
}

/**
 * Parses `cuic dev <action> [--target <target>]`.
 *
 * Goes through the shared parser rather than a local `while` loop: this site used to call
 * `normalizePlatform`, whose alias table did not contain `ios`, so `cuic dev restart --target ios`
 * failed with "unknown platform 'ios'" on the one platform the framework has device evidence for.
 * Routing through `parseTargetOption` also makes `--target=x` behave like `--target x` here, which
 * the local loop did not accept at all.
 *
 * `--target` stays optional and defaults to the host platform. That is the existing behaviour and
 * `parseDefaultsTargetToTheHostAndAcceptsAnOverride` pins it; the capability table declares `dev` as
 * requiring a target, which was already wrong before this change and is not fixed by breaking the
 * callers that rely on the default.
 */
func parseDevRequest(args: Array<String>, start: Int64): (String, String) {
    if (start >= args.size) {
        throw CuicError("dev requires an action: ${joinDevActions()}")
    }
    let action = args[start]
    if (!DEV_ACTIONS.contains(action)) {
        throw CuicError("unknown dev action '${action}'; expected ${joinDevActions()}")
    }
    let request = parseTargetOption(args[start + 1..])
    for (leftover in request.rest) {
        throw CuicError("unknown dev option '${leftover}'")
    }
    (action, request.resolvedOr(hostPlatform()))
}

/** True when an action name is part of the vocabulary; used by the dispatcher and by tests. */
func commandIsDev(action: String): Bool {
    DEV_ACTIONS.contains(action)
}

/** Actions joined for an error message; `Array` has no `joinToString` in this toolchain. */
func joinDevActions(): String {
    var out = ""
    var first = true
    for (action in DEV_ACTIONS) {
        if (!first) { out += ", " }
        out += action
        first = false
    }
    out
}

/**
 * `cuic dev <action> [--target <platform>]`.
 *
 * `build` runs the real incremental build and reports what changed. The other four actions are
 * accepted names that report `unsupported` with the specific reason, so a caller never mistakes a
 * no-op for a restart.
 */
func devCommand(args: Array<String>, start: Int64): Int64 {
    let (action, target) = parseDevRequest(args, start)
    if (!devActionSupported(action)) {
        println(unsupportedDevReport(action, target).describe())
        return 0
    }
    return runDevBuild(target)
}

/** Runs `cjpm build -i` and attributes the change from before/after fingerprints. */
func runDevBuild(target: String): Int64 {
    let sourceBefore = fingerprintDevSources()
    let artifactBefore = fingerprintDevArtifact()
    let result = executeDevBuild()
    let sourceAfter = fingerprintDevSources()
    let artifactAfter = fingerprintDevArtifact()
    let change = classifyDevChange(sourceBefore, sourceAfter, artifactBefore, artifactAfter)
    if (result != 0) {
        println(DevReport("build", target, change, false,
            "cjpm build -i exited ${result}").describe())
        return result
    }
    println(DevReport("build", target, change, true, "").describe())
    0
}

/** Source fingerprint: newest mtime and total size under `src/`. */
func fingerprintDevSources(): DevFingerprint {
    fingerprintTree("src")
}

/** Artifact fingerprint: the newest mtime and total size under `target/`. */
func fingerprintDevArtifact(): DevFingerprint {
    fingerprintTree("target")
}

/**
 * Walks a tree and folds it into one fingerprint.
 *
 * Size plus newest mtime, not a content hash: the question is "did anything move between two
 * builds in this session", and hashing the tree twice per build would cost more than the build it
 * measures.
 */
func fingerprintTree(root: String): DevFingerprint {
    if (!exists(Path(root))) { return DevFingerprint.missing() }
    var accumulator = DevFingerprintAccumulator()
    walkDevTree(Path(root), accumulator)
    if (!accumulator.seen) { return DevFingerprint.missing() }
    DevFingerprint(true, accumulator.bytes, accumulator.newestMillis)
}

class DevFingerprintAccumulator {
    var bytes: Int64 = 0
    var newestMillis: Int64 = 0
    var seen = false

    init() {}
}

func walkDevTree(path: Path, accumulator: DevFingerprintAccumulator): Unit {
    let info = FileInfo(path.toString())
    if (!info.isDirectory()) {
        accumulator.seen = true
        accumulator.bytes += info.size
        // A modification time the platform declines to report must not abort the fingerprint:
        // one unreadable stamp would turn every build into an error instead of a measurement.
        // Such a file still counts toward the byte total, which is enough to notice a change.
        try {
            let stamp = info.lastModificationTime.toUnixTimeStamp().toSeconds()
            if (stamp > accumulator.newestMillis) { accumulator.newestMillis = stamp }
        } catch (_: Exception) {
            ()
        }
        return
    }
    let directory = Directory.readFrom(path)
    for (entry in directory) {
        walkDevTree(path.join(entry.name), accumulator)
    }
}

/**
 * Runs the incremental build in the directory that owns the sources.
 *
 * `cuic dev` resolves `src`/`target` relative to the process working directory, so the build has
 * to run there too — otherwise the fingerprints describe one tree while the build touches another
 * and the attribution silently compares unrelated things. The return value is reported either way;
 * a failed build is a fact, not something to swallow.
 */
func executeDevBuild(): Int64 {
    let result = execDevBuild()
    result
}

private func execDevBuild(): Int64 {
    let (code, out, err) = executeWithOutput("cjpm", ["build", "-i"])
    classMarker(code, out, err)
}

private func classMarker(code: Int64, out: Array<UInt8>, err: Array<UInt8>): Int64 {
    if (code != 0 && err.size > 0) {
        println("dev build stderr: " + String.fromUtf8(err))
    }
    code
}
