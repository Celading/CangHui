package cuic

/*
 * D1–D3 acceptance: a dev build says what it changed, and never says "hot reload".
 *
 * The attribution is a pure function over fingerprints, so the interesting cases (nothing moved,
 * only the link moved) are exactly testable without running a real build.
 */

private func present(bytes: Int64, mtime: Int64): DevFingerprint {
    DevFingerprint(true, bytes, mtime)
}

private func absent(): DevFingerprint {
    DevFingerprint.missing()
}

@Test
func firstBuildIsAHostRebuild(): Unit {
    let kind = classifyDevChange(present(10, 100), present(10, 100), absent(), present(20, 200))
    @Expect(devChangeKindName(kind), "host_rebuilt")
}

@Test
func unchangedSourcesAndArtifactReportNothing(): Unit {
    // A rebuild that produced identical bytes is not progress.
    let kind = classifyDevChange(present(10, 100), present(10, 100),
        present(20, 200), present(20, 200))
    @Expect(devChangeKindName(kind), "nothing")
}

@Test
func changedSourcesReportSourceRecompiled(): Unit {
    let kind = classifyDevChange(present(10, 100), present(11, 150), present(20, 200), present(21, 260))
    @Expect(devChangeKindName(kind), "source_recompiled")
}

@Test
func artifactMovedWithUnchangedSourcesIsARelink(): Unit {
    // This is the case the order cares about: the artifact changed but no source did. Calling that
    // "source recompiled" would misreport the cost, and calling it "nothing" would hide a change.
    let kind = classifyDevChange(present(10, 100), present(10, 100), present(20, 200), present(20, 260))
    @Expect(devChangeKindName(kind), "relinked")
}

@Test
func hotReloadIsNeverClaimed(): Unit {
    // The sentence from the order, in code: incremental compilation is not hot reload.
    @Expect(hotReloadSupported(), false)
    let report = DevReport("build", "macos", DevChangeKind.SourceRecompiled, true, "")
    // No `hot_reload` field at all: a field named after an unimplemented feature invites a reader
    // to believe it exists and is merely off.
    @Expect(!report.describe().contains("hot"))
    @Expect(!report.describe().contains("reload"))
}

@Test
func aBuildNeverReportsAFullRestart(): Unit {
    // A build cannot restart a host; only a restart action can, and that action is unsupported.
    let report = DevReport("build", "macos", DevChangeKind.SourceRecompiled, true, "")
    @Expect(!report.describe().contains("full_restart"))
}

@Test
func unsupportedActionsSaySoWithAReason(): Unit {
    for (action in ["start", "restart", "restore", "replay"]) {
        @Expect(devActionSupported(action), false)
        let report = unsupportedDevReport(action, "macos")
        @Expect(report.supported, false)
        @Expect(report.describe().contains("supported=no"))
        @Expect(!report.detail.isEmpty())
    }
    // Only `build` is implemented.
    @Expect(devActionSupported("build"), true)
}

@Test
func everyActionNameIsInTheVocabulary(): Unit {
    @Expect(DEV_ACTIONS.size, 5)
    for (action in DEV_ACTIONS) {
        @Expect(commandIsDev(action), true)
    }
    @Expect(commandIsDev("frobnicate"), false)
}

@Test
func devReportCarriesTargetAndChange(): Unit {
    let report = DevReport("build", "ios", DevChangeKind.Relinked, true, "")
    let text = report.describe()
    @Expect(text.contains("protocol=canghui.dev.session.v1"))
    @Expect(text.contains("action=build"))
    @Expect(text.contains("target=ios"))
    @Expect(text.contains("change=relinked"))
    @Expect(text.contains("supported=yes"))
}

@Test
func parseRejectsUnknownActionAndOption(): Unit {
    var rejected = false
    try {
        let _ = parseDevRequest(["dev", "frobnicate"], 1)
    } catch (_: CuicError) {
        rejected = true
    }
    @Expect(rejected, true)

    var rejectedOption = false
    try {
        let _ = parseDevRequest(["dev", "build", "--frob"], 1)
    } catch (_: CuicError) {
        rejectedOption = true
    }
    @Expect(rejectedOption, true)
}

@Test
func parseDefaultsTargetToTheHostAndAcceptsAnOverride(): Unit {
    let (action, target) = parseDevRequest(["dev", "build"], 1)
    @Expect(action, "build")
    @Expect(target, hostPlatform())
    let (_, explicit) = parseDevRequest(["dev", "build", "--target", "macos"], 1)
    @Expect(explicit, "macos")
}

@Test
func fingerprintMissingTreeIsAbsent(): Unit {
    let missing = fingerprintTree("target/definitely-not-a-real-directory-xyz")
    @Expect(missing.exists, false)
    @Expect(missing.describe(), "absent")
}
