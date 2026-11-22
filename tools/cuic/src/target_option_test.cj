package cuic

/*
 * U1–U3 acceptance: one target parser, two spellings that agree, and a rejection when a command is
 * handed a target it does not use.
 */

@Test
func bothSpellingsProduceTheSameTarget(): Unit {
    // Two spellings that behave differently is how a script works locally and fails in CI.
    let spaced = parseTargetOption(["--target", "ios"])
    let joined = parseTargetOption(["--target=ios"])
    @Expect(spaced.resolvedOr(""), "ios")
    @Expect(joined.resolvedOr(""), "ios")
}

@Test
func iosIsAKnownTarget(): Unit {
    // iOS was missing from the alias table, so `--target ios` matched nothing while looking accepted.
    @Expect(normalizeTarget("ios"), "ios")
    @Expect(normalizeTarget("ipados"), "ios")
    @Expect(normalizeTarget("IOS"), "ios")
    @Expect(normalizeTarget("mac"), "macos")
    @Expect(normalizeTarget("darwin"), "macos")
    @Expect(normalizeTarget("OSX"), "macos")
    @Expect(normalizeTarget("ohos"), "harmony")
    var inList = false
    for (value in KNOWN_TARGETS) {
        if (value == "ios") { inList = true }
    }
    @Expect(inList, true)
}

@Test
func caseDoesNotChangeTheResult(): Unit {
    // `IOS` and `ios` must not resolve differently.
    @Expect(normalizeTarget("IOS"), normalizeTarget("ios"))
    @Expect(normalizeTarget("MacOS"), normalizeTarget("macos"))
    @Expect(normalizeTarget("HarmonyOS"), normalizeTarget("harmony"))
}

@Test
func unknownTargetIsRejectedWithTheVocabulary(): Unit {
    var rejected = false
    var message = ""
    try {
        let _ = normalizeTarget("frobos")
    } catch (error: CuicError) {
        rejected = true
        message = error.message
    }
    @Expect(rejected)
    @Expect(message.contains("macos"))
    @Expect(message.contains("ios"))
}

@Test
func missingValueIsAnErrorNotAnEmptyString(): Unit {
    // An empty platform matches nothing and would look like "no payload installed".
    for (args in [["--target"], ["--target="]]) {
        var rejected = false
        try {
            let _ = parseTargetOption(args)
        } catch (_: CuicError) {
            rejected = true
        }
        @Expect(rejected, true)
    }
}

@Test
func repeatedTargetIsRejected(): Unit {
    var rejected = false
    try {
        let _ = parseTargetOption(["--target", "ios", "--target", "macos"])
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)
}

@Test
func unrelatedArgumentsArePassedThrough(): Unit {
    let request = parseTargetOption(["--json", "--target", "harmony", "--verbose"])
    @Expect(request.resolvedOr(""), "harmony")
    @Expect(request.rest.size, 2)
    @Expect(request.rest[0], "--json")
    @Expect(request.rest[1], "--verbose")
}

@Test
func targetAgnosticCommandRejectsATarget(): Unit {
    // Silently ignoring it is how a caller concludes the tool respected a target it never looked at.
    let capability = cuicTargetCapability("doctor")
    @Expect(!capability.distinguishesTargets())
    var rejected = false
    try {
        let _ = validateTargetForCommand("doctor", parseTargetOption(["--target", "ios"]))
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)
    // And with no target it is fine.
    @Expect(validateTargetForCommand("doctor", parseTargetOption([])).isNone())
}

@Test
func commandThatNeedsATargetSaysSo(): Unit {
    let capability = cuicTargetCapability("dev")
    @Expect(capability.distinguishesTargets())
    @Expect(capability.targetRequired)
    var rejected = false
    try {
        let _ = validateTargetForCommand("dev", parseTargetOption([]))
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)
    // With one it resolves.
    let resolved = validateTargetForCommand("dev", parseTargetOption(["--target", "macos"]))
    @Expect(resolved.getOrThrow(), "macos")
}

@Test
func commandRejectsATargetItDoesNotSupport(): Unit {
    // `package` builds artifacts for three platforms, not six.
    let capability = cuicTargetCapability("package")
    @Expect(capability.supports("macos"))
    @Expect(capability.supports("ios"), false)
    var rejected = false
    try {
        let _ = validateTargetForCommand("package", parseTargetOption(["--target", "ios"]))
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)
}

@Test
func capabilityTableDescribesItself(): Unit {
    @Expect(cuicTargetCapability("doctor").describe(), "doctor: target-agnostic")
    @Expect(cuicTargetCapability("dev").describe().contains("(required)"))
    @Expect(cuicTargetCapability("toolchain").describe().contains("(optional)"))
}

@Test
func noPlatformNamespaceIsCreated(): Unit {
    // The order is explicit: `--target` stays a flag, not a namespace.
    for (platform in KNOWN_TARGETS) {
        let capability = cuicTargetCapability(platform)
        @Expect(!capability.distinguishesTargets())
    }
}

@Test
func targetVocabularyHasNoDuplicates(): Unit {
    var seen = ""
    for (value in KNOWN_TARGETS) {
        let marker = "|" + value + "|"
        let already = seen.contains(marker)
        @Expect(already, false)
        seen += marker
    }
}
