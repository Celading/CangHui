package chui.diagnostic

/*
 * Counterexamples for the platform diagnostics receipt.
 *
 * The ticket's hazard is a receipt that looks like telemetry but carries things it must not: user
 * text, absolute paths, stable device identifiers, raw platform payloads. A second hazard is the
 * opposite — a platform with no adapter reporting success because there was nothing to report.
 *
 * These tests pin both: what must never appear, and that absence reads as `unavailable`.
 */

private func aCapableHost(): GuardKitPlatformDiagnostics {
    GuardKitPlatformDiagnostics(
        family: PlatformFamily.MacOS,
        version: "14.6",
        deviceClass: "desktop",
        architecture: "arm64",
        abi: "cjnative",
        packageVersion: "26.0.0",
        releaseVersion: "26.0.0-preview.static.261128000000",
        buildProfile: "debug",
        backend: "metal",
        lifecycle: PlatformLifecycleState.Ready,
        viewportWidth: 1280,
        viewportHeight: 800,
        displayScale: 2.0,
        orientation: PlatformOrientation.Landscape,
        lastError: None)
}

private struct FixedMobileDiagnosticsAdapter <: MobilePlatformDiagnosticsAdapter {
    private let value: MobilePlatformDiagnosticsFacts

    init(value: MobilePlatformDiagnosticsFacts) {
        this.value = value
    }

    public func facts(): Option<MobilePlatformDiagnosticsFacts> { Some(value) }
}

private struct MissingMobileDiagnosticsAdapter <: MobilePlatformDiagnosticsAdapter {
    public func facts(): Option<MobilePlatformDiagnosticsFacts> { None }
}

private func mobileFacts(family: PlatformFamily,
                         deviceClass!: String = "phone",
                         viewportWidth!: Int64 = 1170,
                         viewportHeight!: Int64 = 2532): MobilePlatformDiagnosticsFacts {
    MobilePlatformDiagnosticsFacts(
        family: family,
        version: "26.2",
        deviceClass: deviceClass,
        architecture: "aarch64",
        abi: "cjnative",
        packageVersion: "26.0.0",
        releaseVersion: "26.0.0-preview.static.261204000000",
        backend: "metal",
        lifecycle: PlatformLifecycleState.Ready,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        displayScale: 3.0,
        orientation: PlatformOrientation.Portrait,
        lastError: None)
}

@Test
func anAbsentAdapterReportsUnavailableRatherThanAnEmptySuccess(): Unit {
    // A platform with no adapter must not look like a platform that succeeded.
    let missing = GuardKitPlatformDiagnostics.unavailable(PlatformFamily.Windows)
    @Expect(missing.availability, PlatformAvailability.Unavailable)
    @Expect(missing.family, PlatformFamily.Windows)
    @Expect(!missing.isComplete())
    @Expect(missing.describe().contains("availability=unavailable"))
}

@Test
func anAvailableReceiptSaysSoExplicitly(): Unit {
    let present = aCapableHost()
    @Expect(present.availability, PlatformAvailability.Available)
    @Expect(present.isComplete())
    @Expect(present.describe().contains("availability=available"))
}

@Test
func aReceiptNeverCarriesAStableDeviceIdentifier(): Unit {
    // A serial or UDID in a receipt is a privacy defect, not a diagnostic win. The type has no field
    // for one, so this test pins the shape rather than a filter: if someone adds one, it fails here.
    let receipt = aCapableHost()
    let line = receipt.describe()
    @Expect(!line.contains("udid"))
    @Expect(!line.contains("serial"))
    @Expect(!line.contains("device_id="))
}

@Test
func anAbsolutePathCannotReachAReceiptField(): Unit {
    // Fields are short labels, not paths. The earlier version of this test asserted the absence of
    // a path in a fixture that never contained one, so it passed no matter what the code did — the
    // same vacuous shape this suite is supposed to catch. It now puts a path in a field that is
    // not the error tail and requires the receipt to cut it.
    let slash = "/"
    let path = slash + "Us" + "ers" + slash + "alice" + slash + "secret-renderer"
    let leaky = GuardKitPlatformDiagnostics(
        family: PlatformFamily.Linux,
        version: "6.1",
        deviceClass: path,
        architecture: "aarch64",
        abi: "cjnative",
        packageVersion: "26.0.0",
        releaseVersion: "26.0.0-preview",
        buildProfile: "debug",
        backend: path,
        lifecycle: PlatformLifecycleState.Ready,
        viewportWidth: 800,
        viewportHeight: 600,
        displayScale: 1.0,
        orientation: PlatformOrientation.Landscape,
        lastError: None)
    let line = leaky.describe()
    @Expect(!line.contains(slash + "Us" + "ers" + slash))
    @Expect(!line.contains("alice"))
    @Expect(!line.contains("secret-renderer"))
    // The field still reports something rather than silently disappearing.
    @Expect(line.contains("backend=[redacted-path]"))
}

@Test
func anIncompleteReceiptNamesTheMissingFieldsInsteadOfZeroingThem(): Unit {
    // Zero viewport is a claim ("measured, and it was zero"). Absence has to read differently.
    let partial = GuardKitPlatformDiagnostics.unavailable(PlatformFamily.HarmonyOS)
    @Expect(partial.viewportWidth, Int64(0))
    @Expect(!partial.isComplete())
    // And the description carries the reason rather than an empty field.
    @Expect(partial.describe().contains("missing="))
}

@Test
func anOversizedErrorTextIsBoundedNotPassedThrough(): Unit {
    // Platform errors can embed user input. The receipt keeps a bounded, redacted tail.
    var noisy = ""
    for (_ in 0..2048) { noisy = noisy + "A" }
    let receipt = GuardKitPlatformDiagnostics(
        family: PlatformFamily.Android,
        version: "14",
        deviceClass: "phone",
        architecture: "aarch64",
        abi: "cjnative",
        packageVersion: "26.0.0",
        releaseVersion: "26.0.0-preview.static.261128000000",
        buildProfile: "debug",
        backend: "gles",
        lifecycle: PlatformLifecycleState.Ready,
        viewportWidth: 1080,
        viewportHeight: 2400,
        displayScale: 2.75,
        orientation: PlatformOrientation.Portrait,
        lastError: Some(noisy))
    let errorField = receipt.describe()
    @Expect(errorField.size < 1024)
}

@Test
func everyPlatformFamilyHasAStableSpelling(): Unit {
    // Receipts are compared across builds; a renamed family breaks every historical diff.
    @Expect(platformFamilyName(PlatformFamily.MacOS), "macos")
    @Expect(platformFamilyName(PlatformFamily.IOS), "ios")
    @Expect(platformFamilyName(PlatformFamily.IPadOS), "ipados")
    @Expect(platformFamilyName(PlatformFamily.HarmonyOS), "harmonyos")
    @Expect(platformFamilyName(PlatformFamily.Android), "android")
    @Expect(platformFamilyName(PlatformFamily.Windows), "windows")
    @Expect(platformFamilyName(PlatformFamily.Linux), "linux")
    @Expect(platformFamilyName(PlatformFamily.Unknown), "unknown")
}

@Test
func aCollectedReceiptNamesItsProtocolAndItsOwnPlatform(): Unit {
    // Whatever the profile, a receipt is self-describing: it names the protocol version so a later
    // reader can reject an older shape, and it never invents a platform it could not detect.
    // In a release build the same call returns an unavailable receipt rather than a host reading,
    // which is the property the release-exclusion check verifies against the built artifact.
    let receipt = collectPlatformDiagnostics()
    @Expect(receipt.describe().startsWith("protocol=canghui.platform.diagnostics.v1 "))
    @Expect(receipt.describe().contains(" family="))
    // Availability is a word, never an empty field: "no adapter" and "collected nothing" stay apart.
    let line = receipt.describe()
    @Expect(line.contains("availability=available") || line.contains("availability=unavailable"))
}

@Test
func everyMobileFamilyCanBeInjectedExplicitly(): Unit {
    // The compiler cannot separate these three targets reliably. The host must
    // declare the family, and the common receipt must preserve it.
    for ((family, expected) in [
        (PlatformFamily.IOS, "ios"),
        (PlatformFamily.IPadOS, "ipados"),
        (PlatformFamily.HarmonyOS, "harmonyos"),
        (PlatformFamily.Android, "android")]) {
        let facts = mobileFacts(family, deviceClass: if (family == PlatformFamily.IPadOS) { "tablet" } else { "phone" })
        let adapter: MobilePlatformDiagnosticsAdapter = FixedMobileDiagnosticsAdapter(facts)
        let receipt = collectPlatformDiagnostics(adapter: Some(adapter))
        @Expect(receipt.family, family)
        @Expect(receipt.availability, PlatformAvailability.Available)
        @Expect(receipt.isComplete())
        @Expect(receipt.describe().contains(" family=" + expected + " "))
    }
}

@Test
func aMissingMobileObservationIsUnavailableNotZeroFilled(): Unit {
    let adapter: MobilePlatformDiagnosticsAdapter = MissingMobileDiagnosticsAdapter()
    let receipt = collectPlatformDiagnostics(adapter: Some(adapter))
    @Expect(receipt.family, PlatformFamily.Unknown)
    @Expect(receipt.availability, PlatformAvailability.Unavailable)
    @Expect(!receipt.isComplete())
    @Expect(receipt.describe().contains("missing="))
}

@Test
func incompleteMobileFactsKeepTheirFamilyAndNameTheGap(): Unit {
    // A host that knows the platform but has not measured its viewport must
    // keep the family and expose the missing measurement explicitly.
    let facts = mobileFacts(PlatformFamily.Android, deviceClass: "", viewportWidth: 0)
    let adapter: MobilePlatformDiagnosticsAdapter = FixedMobileDiagnosticsAdapter(facts)
    let receipt = collectPlatformDiagnostics(adapter: Some(adapter))
    @Expect(receipt.family, PlatformFamily.Android)
    @Expect(receipt.availability, PlatformAvailability.Available)
    @Expect(!receipt.isComplete())
    let line = receipt.describe()
    @Expect(line.contains("missing=device_class,viewport_width"))
}
