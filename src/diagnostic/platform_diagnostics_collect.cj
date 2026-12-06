package chui.diagnostic

/*
 * Debug-side collection.
 *
 * The platform is decided at compile time, not by inspecting the environment. A process cannot
 * reliably ask itself what OS it runs on: the variables that look like they answer it (`OS`,
 * `OSTYPE`, `PROCESSOR_ARCHITECTURE`) are shell conventions that are simply absent on macOS and
 * Linux, so an environment-based detector reports `unknown` on the platform it is running on. The
 * compiler already knows the target, so `@When` is the honest source for the desktop families.
 *
 * Mobile families are not separable at compile time in this repository: a HarmonyOS, Android and
 * iOS build all present as a POSIX target with a host-provided adapter. Their receipts are
 * therefore `unavailable` here and a host adapter fills them — which is exactly the provider
 * boundary the diagnostics contract is meant to sit behind.
 */

@When[os == "macOS"]
internal func compiledPlatformFamily(): PlatformFamily { PlatformFamily.MacOS }

@When[os == "Linux"]
internal func compiledPlatformFamily(): PlatformFamily { PlatformFamily.Linux }

@When[os == "Windows"]
internal func compiledPlatformFamily(): PlatformFamily { PlatformFamily.Windows }

@When[os != "macOS" && os != "Linux" && os != "Windows"]
internal func compiledPlatformFamily(): PlatformFamily { PlatformFamily.Unknown }

/**
 * Collects the minimum useful receipt for this process.
 *
 * Fields this layer cannot determine are left empty rather than filled with a guess, and `missing=`
 * then names them. This never reads user content, never enumerates files, and never touches a
 * stable device identifier.
 */
@When[debug]
public func collectPlatformDiagnostics(
    backend!: String = "",
    adapter!: ?MobilePlatformDiagnosticsAdapter = None
): GuardKitPlatformDiagnostics {
    match (adapter) {
        case Some(host) =>
            match (host.facts()) {
                case Some(facts) => return GuardKitPlatformDiagnostics.fromMobileFacts(facts)
                case None => return GuardKitPlatformDiagnostics.unavailable(PlatformFamily.Unknown)
            }
        case None => ()
    }
    let family = compiledPlatformFamily()
    if (family == PlatformFamily.Unknown) {
        // No compile-time family and no host adapter: say so instead of inventing one.
        return GuardKitPlatformDiagnostics.unavailable(family)
    }
    GuardKitPlatformDiagnostics(
        family: family,
        version: "",
        deviceClass: "",
        architecture: "",
        abi: "cjnative",
        packageVersion: packageVersionLabel(),
        releaseVersion: releaseVersionLabel(),
        buildProfile: "debug",
        backend: if (backend.isEmpty()) { "sdl" } else { backend },
        lifecycle: PlatformLifecycleState.Unknown,
        viewportWidth: 0,
        viewportHeight: 0,
        displayScale: 0.0,
        orientation: PlatformOrientation.Unknown,
        lastError: None)
}

/** The line version this module was built as. Empty means "not compiled in". */
@When[debug]
internal func packageVersionLabel(): String { "26.0.0" }

/** Composed release version, or empty when no channel declaration was compiled in. */
@When[debug]
internal func releaseVersionLabel(): String { "26.0.0-preview" }
