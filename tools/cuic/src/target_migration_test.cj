package cuic

/*
 * T1–T3 acceptance: the three sites that kept their own `--target` loop now share one parser.
 *
 * The bug these pin was not "the parser is missing an alias". It was that two alias tables existed
 * and had drifted: `normalizePlatform` did not know `ios`, and `toolchain discover` compared the raw
 * argument, so `--target IOS` filtered nothing and exited 0. A silent unfiltered answer is worse than
 * an error, because it looks like the command did what was asked.
 */

@Test
func devAcceptsIosThroughTheSharedParser(): Unit {
    // Before: `cuic dev restart --target ios` -> "unknown platform 'ios'" on a platform the
    // framework has device evidence for.
    let (action, target) = parseDevRequest(["dev", "restart", "--target", "ios"], 1)
    @Expect(action, "restart")
    @Expect(target, "ios")
}

@Test
func devNormalisesTheSpellingsPeopleActuallyType(): Unit {
    let (_, ipados) = parseDevRequest(["dev", "restart", "--target", "ipados"], 1)
    @Expect(ipados, "ios")
    let (_, upper) = parseDevRequest(["dev", "build", "--target", "IOS"], 1)
    @Expect(upper, "ios")
    let (_, darwin) = parseDevRequest(["dev", "build", "--target", "darwin"], 1)
    @Expect(darwin, "macos")
}

@Test
func devAcceptsTheEqualsForm(): Unit {
    // The old local loop only understood `--target x`; a script using `--target=x` failed here and
    // worked in `ci plan`, which is exactly the two-spellings-two-behaviours problem.
    let (_, target) = parseDevRequest(["dev", "build", "--target=ios"], 1)
    @Expect(target, "ios")
}

@Test
func devStillDefaultsToTheHostWhenNoTargetIsGiven(): Unit {
    // This is the behaviour that must NOT change: making `--target` mandatory because the capability
    // table says "required" would break callers that rely on the default.
    let (_, target) = parseDevRequest(["dev", "build"], 1)
    @Expect(target, hostPlatform())
}

@Test
func devRejectsAMissingTargetValueAndARepeat(): Unit {
    var missing = false
    try {
        let _ = parseDevRequest(["dev", "build", "--target"], 1)
    } catch (_: CuicError) {
        missing = true
    }
    @Expect(missing, true)

    var repeated = false
    try {
        let _ = parseDevRequest(["dev", "build", "--target", "ios", "--target", "macos"], 1)
    } catch (_: CuicError) {
        repeated = true
    }
    @Expect(repeated, true)
}

@Test
func devRejectsAnUnknownPlatformInsteadOfAcceptingIt(): Unit {
    // `toolchain discover` used to accept anything here and filter nothing.
    var rejected = false
    try {
        let _ = parseDevRequest(["dev", "build", "--target", "nosuchtarget"], 1)
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)
}

@Test
func isPlatformAndNormalizeTargetShareOneVocabulary(): Unit {
    // The drift guard. `isPlatform` decides whether a positional argument is a platform and
    // `normalizeTarget` decides what it means; if they disagree, a word can be accepted as a
    // platform and then fail to normalise (or the reverse).
    for (value in ["macos", "ios", "ipados", "android", "harmony", "ohos", "linux", "windows", "win"]) {
        @Expect(isPlatform(value), true)
    }
    @Expect(isPlatform("nosuchtarget"), false)
    // Every name `isPlatform` accepts must normalise to something `KNOWN_TARGETS` lists.
    for (value in ["mac", "macos", "darwin", "osx", "ios", "ipados", "win", "windows", "win32",
                   "linux", "android", "harmony", "ohos", "harmonyos"]) {
        @Expect(isPlatform(value), true)
        let normalised = normalizePlatform(value)
        @Expect(KNOWN_TARGETS.contains(normalised), true)
    }
}

@Test
func normalizePlatformStillAnswersForTheOldCallSites(): Unit {
    // Ten call sites depend on this function; forwarding it must not change any existing answer.
    @Expect(normalizePlatform("mac"), "macos")
    @Expect(normalizePlatform("darwin"), "macos")
    @Expect(normalizePlatform("win"), "windows")
    @Expect(normalizePlatform("linux"), "linux")
    @Expect(normalizePlatform("harmony"), "harmony")
    @Expect(normalizePlatform("ohos"), "harmony")
    // And it gained the two spellings it was missing.
    @Expect(normalizePlatform("ios"), "ios")
    @Expect(normalizePlatform("ipados"), "ios")
}

@Test
func normalizePlatformKeepsItsOwnErrorMessage(): Unit {
    // Callers and users match on this wording; forwarding must not leak the parser's message
    // ("unknown target ...") into a site that has always said "unknown platform".
    var message = ""
    try {
        let _ = normalizePlatform("nosuchtarget")
    } catch (error: CuicError) {
        message = error.message
    }
    @Expect(message.contains("unknown platform"), true)
}
