package cuic

import std.collection.{ArrayList, HashMap}
import std.fs.{Directory, Path, exists}
import std.env.getVariable

/*
 * cuic provisioning root: the layout, how a payload path is formed, and what can be discovered
 * without installing anything.
 *
 * Deliberately no download and no install. Installing means fetching, verifying and landing
 * atomically; the failure modes of those three (half-installed tree, failed checksum mid-commit,
 * two installers racing) cannot be exercised honestly without a real remote and real payloads. An
 * installer that parses arguments correctly but has never fetched a byte would give a false
 * confidence that is worse than its absence.
 *
 * What is here is everything that can be verified against a directory on disk: the shape of the
 * root, the validation of every path segment, read-only discovery with a stable order, and a
 * decision record.
 */

/** One kind of payload the root can hold. */
enum ProvisionKind {
    | Toolchain
    | Sdk
    | Provider

    func directory(): String {
        match (this) {
            case Toolchain => "toolchains"
            case Sdk => "sdks"
            case Provider => "providers"
        }
    }

    static func parse(value: String): ?ProvisionKind {
        match (value) {
            case "toolchain" => Some(Toolchain)
            case "sdk" => Some(Sdk)
            case "provider" => Some(Provider)
            case _ => None
        }
    }

    func label(): String {
        match (this) {
            case Toolchain => "toolchain"
            case Sdk => "sdk"
            case Provider => "provider"
        }
    }
}

/** The seven directories that must exist for a root to be usable. */
let PROVISION_REQUIRED_DIRECTORIES: Array<String> = [
    "cuic", "toolchains", "sdks", "providers", "indexes", "locks", "receipts",
]

/**
 * Where the provisioning root lives.
 *
 * `CUIC_HOME` first so a test or a CI lane can point somewhere disposable; otherwise `~/.cuic`.
 * A test that wrote into the real home directory would be a side effect nobody asked for.
 */
func provisionRootPath(): String {
    match (getVariable("CUIC_HOME")) {
        case Some(value) => if (!value.isEmpty()) { value } else { defaultProvisionRoot() }
        case None => defaultProvisionRoot()
    }
}

func defaultProvisionRoot(): String {
    joinPath(homeDirectory(), ".cuic")
}

func homeDirectory(): String {
    match (getVariable("HOME")) {
        case Some(value) => value
        case None => currentDirectory()
    }
}

/** Result of looking at a root without touching it. */
struct ProvisionRootState {
    let root: String
    let exists: Bool
    let missing: Array<String>

    init(root: String, exists: Bool, missing: Array<String>) {
        this.root = root
        this.exists = exists
        this.missing = missing
    }

    func usable(): Bool { exists && missing.isEmpty() }

    func describe(): String {
        if (!exists) {
            return "root=${redactHome(root)} state=absent missing=${missing.size}"
        }
        "root=${redactHome(root)} state=${if (usable()) { "ready" } else { "incomplete" }}" +
            " missing=${missing.size}"
    }
}

/**
 * Inspects a root without creating anything.
 *
 * `cuic doctor` uses this. A check that silently creates directories cannot be used to answer
 * "is this machine provisioned?", because running it changes the answer.
 */
func inspectProvisionRoot(root: String): ProvisionRootState {
    if (!exists(Path(root))) {
        return ProvisionRootState(root, false, PROVISION_REQUIRED_DIRECTORIES)
    }
    let missing = ArrayList<String>()
    for (name in PROVISION_REQUIRED_DIRECTORIES) {
        if (!exists(Path(joinPath(root, name)))) {
            missing.add(name)
        }
    }
    ProvisionRootState(root, true, missing.toArray())
}

/**
 * Creates the root layout. Idempotent: an existing root is left alone, never re-created.
 *
 * Separate from `inspectProvisionRoot` on purpose. The caller that wants to change the machine has
 * to say so; the caller that wants to know the state must not.
 */
func ensureProvisionRoot(root: String): ProvisionRootState {
    for (name in PROVISION_REQUIRED_DIRECTORIES) {
        let path = joinPath(root, name)
        if (!exists(Path(path))) {
            Directory.create(path, recursive: true)
        }
    }
    inspectProvisionRoot(root)
}

/** One payload already present on disk. */
struct ProvisionEntry {
    let kind: ProvisionKind
    let target: String
    let name: String
    let version: String
    let digest: String
    let path: String

    init(kind: ProvisionKind, target: String, name: String, version: String, digest: String,
        path: String) {
        this.kind = kind
        this.target = target
        this.name = name
        this.version = version
        this.digest = digest
        this.path = path
    }

    /** Stable identity used for ordering and for matching against a lock. */
    func identity(): String {
        "${kind.label()}/${target}/${name}/${version}/${digest}"
    }
}

/** True when a path segment is safe to join under the root. */
func provisionSegmentIsSafe(segment: String): Bool {
    if (segment.isEmpty()) { return false }
    if (segment == "." || segment == "..") { return false }
    if (segment.contains("/") || segment.contains("\\")) { return false }
    // A leading dot hides a payload from a directory listing and from discovery.
    if (segment.startsWith(".")) { return false }
    true
}

/**
 * Forms the payload path, refusing any unsafe segment.
 *
 * The root is a write target, so a traversing segment here is the highest-cost injection point in
 * the tool: `..` would let a payload land outside the root and a later install would happily write
 * there.
 */
func provisionPayloadPath(
    root: String,
    kind: ProvisionKind,
    target: String,
    name: String,
    version: String,
    digest: String
): String {
    let segments = [target, name, version, digest]
    for (segment in segments) {
        if (!provisionSegmentIsSafe(segment)) {
            throw CuicError("unsafe provision path segment '${segment}'")
        }
    }
    let kindPath = joinPath(root, kind.directory())
    let targetPath = joinPath(kindPath, target)
    let namePath = joinPath(targetPath, name)
    let versionPath = joinPath(namePath, version)
    joinPath(versionPath, digest)
}

/**
 * Lists what is on disk under one kind.
 *
 * Read-only, and ordered by target/name/version/digest so two runs over the same disk produce the
 * same listing. An unstable order makes two receipts of the same machine incomparable.
 *
 * A missing root yields an empty list: absence is a state to report, not an exception to throw at
 * a caller who asked what is there.
 */
func discoverProvisionEntries(root: String, kind: ProvisionKind): Array<ProvisionEntry> {
    let found = ArrayList<ProvisionEntry>()
    let kindRoot = joinPath(root, kind.directory())
    if (!exists(Path(kindRoot))) { return found.toArray() }
    for (target in sortedChildDirectories(kindRoot)) {
        let targetRoot = joinPath(kindRoot, target)
        for (name in sortedChildDirectories(targetRoot)) {
            let nameRoot = joinPath(targetRoot, name)
            for (version in sortedChildDirectories(nameRoot)) {
                let versionRoot = joinPath(nameRoot, version)
                for (digest in sortedChildDirectories(versionRoot)) {
                    found.add(ProvisionEntry(kind, target, name, version, digest,
                        joinPath(versionRoot, digest)))
                }
            }
        }
    }
    found.toArray()
}

func sortedChildDirectories(parent: String): Array<String> {
    let names = ArrayList<String>()
    if (!exists(Path(parent))) { return names.toArray() }
    let directory = Directory.readFrom(Path(parent))
    for (entry in directory) {
        let child = joinPath(parent, entry.name)
        if (exists(Path(child))) {
            names.add(entry.name)
        }
    }
    names.sort()
    names.toArray()
}

/** What a decision record concluded. Closed, so a receipt can be compared across runs. */
enum ProvisionOutcome {
    | Selected
    | Missing
    | Rejected
    | Unverified

    func label(): String {
        match (this) {
            case Selected => "selected"
            case Missing => "missing"
            case Rejected => "rejected"
            case Unverified => "unverified"
        }
    }
}

/** One recorded decision: what was looked for, what happened, and why. */
struct ProvisionDecision {
    let action: String
    let kind: ProvisionKind
    let target: String
    let name: String
    let version: String
    let digest: String
    let outcome: ProvisionOutcome
    let reason: String

    init(action: String, kind: ProvisionKind, target: String, name: String, version: String,
        digest: String, outcome: ProvisionOutcome, reason: String) {
        this.action = action
        this.kind = kind
        this.target = target
        this.name = name
        this.version = version
        this.digest = digest
        this.outcome = outcome
        this.reason = reason
    }

    func describe(): String {
        "action=${action} kind=${kind.label()} target=${target} name=${name}" +
        " version=${version} digest=${digest} outcome=${outcome.label()}" +
        (if (reason.isEmpty()) { "" } else { " reason=${reason}" })
    }
}

/**
 * Picks one entry for a request, recording why.
 *
 * Exact digest match only. Picking "the newest" would make a build depend on what happens to be on
 * a developer's disk, which is the thing a lock file exists to prevent.
 */
func selectProvisionEntry(
    entries: Array<ProvisionEntry>,
    kind: ProvisionKind,
    target: String,
    name: String,
    version: String,
    digest: String
): ProvisionDecision {
    for (entry in entries) {
        if (entry.kind.label() == kind.label() && entry.target == target && entry.name == name &&
            entry.version == version && entry.digest == digest) {
            return ProvisionDecision("select", kind, target, name, version, digest,
                ProvisionOutcome.Selected, "")
        }
    }
    var sameVersionSeen = false
    for (entry in entries) {
        if (entry.target == target && entry.name == name && entry.version == version) {
            sameVersionSeen = true
        }
    }
    if (sameVersionSeen) {
        // The version exists with a different digest: that is a rejected payload, not a missing one.
        return ProvisionDecision("select", kind, target, name, version, digest,
            ProvisionOutcome.Rejected, "digest mismatch for an installed version")
    }
    ProvisionDecision("select", kind, target, name, version, digest,
        ProvisionOutcome.Missing, "no installed payload matches")
}

/**
 * `cuic toolchain discover [--target <t>]`. Read-only.
 *
 * The `--target` filter used to compare the raw argument against `entry.target`, so `--target IOS`
 * matched nothing and the command printed every entry while exiting 0. That reads as success and
 * silently answers a different question than the one asked — the same failure shape as a build that
 * accepts `--target ios` and does nothing. Now the value is normalised before it is compared, and an
 * unknown platform is rejected instead of filtering to nothing.
 */
func toolchainCommand(args: Array<String>, start: Int64): Int64 {
    if (start >= args.size || args[start] != "discover") {
        println("usage: cuic toolchain discover [--target <platform>]")
        return 0
    }
    let request = try {
        parseTargetOption(args[start + 1..])
    } catch (error: CuicError) {
        println("error: " + error.message)
        return 1
    }
    for (leftover in request.rest) {
        println("error: unknown toolchain option '${leftover}'")
        return 1
    }
    let filter = request.target
    let root = provisionRootPath()
    let state = inspectProvisionRoot(root)
    match (filter) {
        case Some(value) => println(state.describe() + " filter=" + value)
        case None => println(state.describe())
    }
    let kinds: Array<ProvisionKind> = [ProvisionKind.Toolchain, ProvisionKind.Sdk, ProvisionKind.Provider]
    var shown: Int64 = 0
    for (kind in kinds) {
        for (entry in discoverProvisionEntries(root, kind)) {
            let matches = match (filter) {
                case Some(value) => entry.target == value
                case None => true
            }
            if (matches) {
                println("  " + entry.identity())
                shown += 1
            }
        }
    }
    // An empty result under a filter must say so, otherwise "filtered to nothing" and "root has
    // nothing" print the same thing.
    match (filter) {
        case Some(value) => if (shown == 0) { println("  (no entries for target " + value + ")") }
        case None => ()
    }
    0
}

/** Hides the home prefix so a receipt can be pasted without carrying an account name. */
func redactHome(value: String): String {
    let home = homeDirectory()
    if (!home.isEmpty() && value.startsWith(home)) {
        return "~" + value[home.size..]
    }
    value
}
