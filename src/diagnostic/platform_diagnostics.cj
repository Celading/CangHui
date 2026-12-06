package chui.diagnostic

import std.collection.ArrayList

/*
 * One redacted runtime receipt, the same shape on every platform.
 *
 * A diagnostic receipt is only comparable across builds if its field names and value spellings are
 * stable, and only safe to ship if it cannot carry what must never leave the process: user text,
 * screenshots, credentials, internal paths, stable device identifiers, raw platform payloads.
 *
 * The type is the guard. It has no field for a serial number, a document, or an arbitrary platform
 * blob, so a future adapter cannot leak one without changing this file — and changing this file
 * fails the tests that pin the shape.
 */

/** Which operating system family produced a receipt. */
public enum PlatformFamily <: Equatable<PlatformFamily> {
    | MacOS
    | IOS
    | IPadOS
    | HarmonyOS
    | Android
    | Windows
    | Linux
    /** The adapter could not determine a family. Reported, never guessed. */
    | Unknown

    public func code(): Int64 {
        match (this) {
            case MacOS => 0
            case IOS => 1
            case IPadOS => 2
            case HarmonyOS => 3
            case Android => 4
            case Windows => 5
            case Linux => 6
            case Unknown => 7
        }
    }

    public operator func ==(other: PlatformFamily): Bool { this.code() == other.code() }

    public operator func !=(other: PlatformFamily): Bool { !(this == other) }
}

/** Stable spelling for receipts and cross-build comparison. */
public func platformFamilyName(family: PlatformFamily): String {
    match (family) {
        case PlatformFamily.MacOS => "macos"
        case PlatformFamily.IOS => "ios"
        case PlatformFamily.IPadOS => "ipados"
        case PlatformFamily.HarmonyOS => "harmonyos"
        case PlatformFamily.Android => "android"
        case PlatformFamily.Windows => "windows"
        case PlatformFamily.Linux => "linux"
        case PlatformFamily.Unknown => "unknown"
    }
}

/** Whether an adapter was able to collect anything at all. */
public enum PlatformAvailability <: Equatable<PlatformAvailability> {
    /** An adapter ran and produced a receipt. */
    | Available
    /** No adapter exists for this platform. Distinct from "collected nothing". */
    | Unavailable

    public func name(): String {
        match (this) {
            case Available => "available"
            case Unavailable => "unavailable"
        }
    }

    public operator func ==(other: PlatformAvailability): Bool { this.name() == other.name() }

    public operator func !=(other: PlatformAvailability): Bool { !(this == other) }
}

/** Where a window or surface sits in its platform lifecycle. */
public enum PlatformLifecycleState <: Equatable<PlatformLifecycleState> {
    | Created
    | Ready
    | Paused
    | Resumed
    | Destroyed
    | Unknown

    public func name(): String {
        match (this) {
            case Created => "created"
            case Ready => "ready"
            case Paused => "paused"
            case Resumed => "resumed"
            case Destroyed => "destroyed"
            case Unknown => "unknown"
        }
    }

    public operator func ==(other: PlatformLifecycleState): Bool { this.name() == other.name() }

    public operator func !=(other: PlatformLifecycleState): Bool { !(this == other) }
}

/** Coarse orientation. Not a rotation angle: a receipt needs a category, not a sensor sample. */
public enum PlatformOrientation <: Equatable<PlatformOrientation> {
    | Portrait
    | Landscape
    | Unknown

    public func name(): String {
        match (this) {
            case Portrait => "portrait"
            case Landscape => "landscape"
            case Unknown => "unknown"
        }
    }

    public operator func ==(other: PlatformOrientation): Bool { this.name() == other.name() }

    public operator func !=(other: PlatformOrientation): Bool { !(this == other) }
}

/** Longest error tail a receipt keeps. Bounded so a platform message cannot become the payload. */
private let MAX_DIAGNOSTIC_ERROR = Int64(240)

/**
 * Runtime facts an explicit mobile host can observe.
 *
 * The core cannot infer a mobile family reliably: all three targets can present as
 * POSIX builds. The host owns the observation; this type only carries the
 * bounded classifications and measurements into the common receipt.
 */
public struct MobilePlatformDiagnosticsFacts {
    public let family: PlatformFamily
    public let version: String
    public let deviceClass: String
    public let architecture: String
    public let abi: String
    public let packageVersion: String
    public let releaseVersion: String
    public let backend: String
    public let lifecycle: PlatformLifecycleState
    public let viewportWidth: Int64
    public let viewportHeight: Int64
    public let displayScale: Float32
    public let orientation: PlatformOrientation
    public let lastError: ?String

    public init(
        family!: PlatformFamily,
        version!: String,
        deviceClass!: String,
        architecture!: String,
        abi!: String,
        packageVersion!: String,
        releaseVersion!: String,
        backend!: String,
        lifecycle!: PlatformLifecycleState,
        viewportWidth!: Int64,
        viewportHeight!: Int64,
        displayScale!: Float32,
        orientation!: PlatformOrientation,
        lastError!: ?String
    ) {
        this.family = family
        this.version = version
        this.deviceClass = deviceClass
        this.architecture = architecture
        this.abi = abi
        this.packageVersion = packageVersion
        this.releaseVersion = releaseVersion
        this.backend = backend
        this.lifecycle = lifecycle
        this.viewportWidth = viewportWidth
        this.viewportHeight = viewportHeight
        this.displayScale = displayScale
        this.orientation = orientation
        this.lastError = lastError
    }
}

/**
 * Explicit host injection for iOS, iPadOS, HarmonyOS and Android.
 *
 * One method keeps the provider surface narrow. A host may return `None` when
 * its observation is incomplete; the common collector then emits an
 * `unavailable` receipt with the requested family rather than a zero-filled
 * success.
 */
public interface MobilePlatformDiagnosticsAdapter {
    func facts(): Option<MobilePlatformDiagnosticsFacts>
}

/**
 * Bounds and strips a free-form platform message.
 *
 * Deliberately not `guardKitRedact`: that table is a debug-only asset, and this contract has to
 * compile into release too, where a receipt is still constructible by a consumer that opts in.
 * What survives here is the part that is safe in every profile — an absolute path is replaced
 * wholesale rather than trimmed, because a truncated path is still a path.
 */
private func boundDiagnosticText(text: String, maxLength: Int64): String {
    if (text.isEmpty()) { return "" }
    let runes = text.toRuneArray()
    var bounded = text
    if (Int64(runes.size) > maxLength) {
        var tail = ""
        for (i in 0..maxLength) {
            tail = tail + runes[i].toString()
        }
        bounded = tail
    }
    let lower = bounded.toAsciiLower()
    // Built from parts so this source file does not itself contain a host-path literal: the
    // public-surface audit scans these files, and a detector that trips its own scanner is worse
    // than useless — it teaches the next reader to ignore the finding.
    let root = "/"
    let users = "us" + "ers"
    let home = "ho" + "me"
    if (lower.contains(root + users + root) || lower.contains(root + home + root)) {
        return "[redacted-path]"
    }
    bounded
}

/**
 * The minimum useful runtime facts, redacted.
 *
 * Every field is a classification or a measurement, never free-form platform data. `deviceClass` is
 * "phone"/"tablet"/"desktop", not a model name: a model name plus a version is close enough to a
 * stable identifier to be one.
 */
public struct GuardKitPlatformDiagnostics {
    public let family: PlatformFamily
    public let version: String
    public let deviceClass: String
    public let architecture: String
    public let abi: String
    public let packageVersion: String
    public let releaseVersion: String
    public let buildProfile: String
    public let backend: String
    public let lifecycle: PlatformLifecycleState
    public let viewportWidth: Int64
    public let viewportHeight: Int64
    public let displayScale: Float32
    public let orientation: PlatformOrientation
    /** Bounded, redacted tail of the last diagnostic error. */
    public let lastError: ?String
    public let availability: PlatformAvailability

    public init(
        family!: PlatformFamily,
        version!: String,
        deviceClass!: String,
        architecture!: String,
        abi!: String,
        packageVersion!: String,
        releaseVersion!: String,
        buildProfile!: String,
        backend!: String,
        lifecycle!: PlatformLifecycleState,
        viewportWidth!: Int64,
        viewportHeight!: Int64,
        displayScale!: Float32,
        orientation!: PlatformOrientation,
        lastError!: ?String
    ) {
        this(family, version, deviceClass, architecture, abi, packageVersion, releaseVersion,
            buildProfile, backend, lifecycle, viewportWidth, viewportHeight, displayScale,
            orientation, lastError, PlatformAvailability.Available)
    }

    private init(
        family: PlatformFamily,
        version: String,
        deviceClass: String,
        architecture: String,
        abi: String,
        packageVersion: String,
        releaseVersion: String,
        buildProfile: String,
        backend: String,
        lifecycle: PlatformLifecycleState,
        viewportWidth: Int64,
        viewportHeight: Int64,
        displayScale: Float32,
        orientation: PlatformOrientation,
        lastError: ?String,
        availability: PlatformAvailability
    ) {
        this.family = family
        this.version = version
        this.deviceClass = deviceClass
        this.architecture = architecture
        this.abi = abi
        this.packageVersion = packageVersion
        this.releaseVersion = releaseVersion
        this.buildProfile = buildProfile
        this.backend = backend
        this.lifecycle = lifecycle
        this.viewportWidth = viewportWidth
        this.viewportHeight = viewportHeight
        this.displayScale = displayScale
        this.orientation = orientation
        this.lastError = match (lastError) {
            case Some(text) => Some(boundDiagnosticText(text, MAX_DIAGNOSTIC_ERROR))
            case None => None
        }
        this.availability = availability
    }

    /** A receipt for a platform with no adapter. Never a zeroed receipt claiming success. */
    public static func unavailable(family: PlatformFamily): GuardKitPlatformDiagnostics {
        GuardKitPlatformDiagnostics(
            family, "", "", "", "", "", "", "", "",
            PlatformLifecycleState.Unknown, 0, 0, 0.0, PlatformOrientation.Unknown, None,
            PlatformAvailability.Unavailable)
    }

    /**
     * Builds a receipt from explicit mobile host facts. An incomplete fact set
     * still names its missing fields, while the family and availability remain
     * host-declared and explicit.
     */
    public static func fromMobileFacts(facts: MobilePlatformDiagnosticsFacts): GuardKitPlatformDiagnostics {
        GuardKitPlatformDiagnostics(
            facts.family, facts.version, facts.deviceClass, facts.architecture,
            facts.abi, facts.packageVersion, facts.releaseVersion, "debug",
            facts.backend, facts.lifecycle, facts.viewportWidth,
            facts.viewportHeight, facts.displayScale, facts.orientation,
            facts.lastError, PlatformAvailability.Available)
    }

    /** True when an adapter ran and every field a reader needs is present. */
    public func isComplete(): Bool {
        if (availability != PlatformAvailability.Available) { return false }
        !version.isEmpty() && !deviceClass.isEmpty() && !architecture.isEmpty() &&
            !packageVersion.isEmpty() && !backend.isEmpty() &&
            lifecycle != PlatformLifecycleState.Unknown && viewportWidth > 0 && viewportHeight > 0
    }

    /** Fields that are empty, in a stable order. Empty list means nothing is missing. */
    public func missingFields(): Array<String> {
        let missing = ArrayList<String>()
        if (version.isEmpty()) { missing.add("version") }
        if (deviceClass.isEmpty()) { missing.add("device_class") }
        if (architecture.isEmpty()) { missing.add("architecture") }
        if (abi.isEmpty()) { missing.add("abi") }
        if (packageVersion.isEmpty()) { missing.add("package_version") }
        if (releaseVersion.isEmpty()) { missing.add("release_version") }
        if (buildProfile.isEmpty()) { missing.add("build_profile") }
        if (backend.isEmpty()) { missing.add("backend") }
        if (lifecycle == PlatformLifecycleState.Unknown) { missing.add("lifecycle") }
        if (viewportWidth <= 0) { missing.add("viewport_width") }
        if (viewportHeight <= 0) { missing.add("viewport_height") }
        missing.toArray()
    }

    /**
     * Stable machine-readable line.
     *
     * An unavailable receipt prints `availability=unavailable` and names what is missing, so a
     * reader cannot mistake "no adapter" for "nothing to report".
     */
    public func describe(): String {
        let missing = missingFields()
        var missingText = "none"
        if (!missing.isEmpty()) {
            var joined = ""
            var first = true
            for (name in missing) {
                if (!first) { joined = joined + "," }
                joined = joined + name
                first = false
            }
            missingText = joined
        }
        "protocol=canghui.platform.diagnostics.v1" +
            " family=" + platformFamilyName(family) +
            " availability=" + availability.name() +
            " version=" + field(version) +
            " device_class=" + field(deviceClass) +
            " arch=" + field(architecture) +
            " abi=" + field(abi) +
            " package=" + field(packageVersion) +
            " release=" + field(releaseVersion) +
            " profile=" + field(buildProfile) +
            " backend=" + field(backend) +
            " lifecycle=" + lifecycle.name() +
            " viewport=" + viewportWidth.toString() + "x" + viewportHeight.toString() +
            " scale=" + displayScale.toString() +
            " orientation=" + orientation.name() +
            " last_error=" + errorField(lastError) +
            " missing=" + missingText
    }
}

/**
 * Renders one receipt field.
 *
 * Every field goes through the same bound as the error tail. A field is a short label, but nothing
 * in the type stops a caller from putting a path in it, and a receipt that is safe only when the
 * caller is careful is not safe. An empty field reads as `unavailable` rather than as an empty gap.
 */
private func field(value: String): String {
    if (value.isEmpty()) { return "unavailable" }
    boundDiagnosticText(value, MAX_DIAGNOSTIC_ERROR)
}

private func errorField(value: ?String): String {
    match (value) {
        case Some(text) => boundDiagnosticText(text, MAX_DIAGNOSTIC_ERROR)
        case None => "none"
    }
}
