package cuic

import std.env.{getVariable, removeVariable, setVariable}
import std.fs.{Directory, exists, removeIfExists}

/**
 * Staging contract tests.
 *
 * These cover the parts `cuic stage harmony` must get right without a
 * HarmonyOS toolchain: the `entry-function` manifest contract, the generated
 * hvigor project shape, and the generated Cangjie/PAGE glue. The end-to-end
 * build is exercised manually (see evidence/STAGING-20261112) because it needs
 * an OHOS Cangjie SDK, a prepared provider pack and DevEco hvigor.
 */
func stagingManifest(entryFunction: String): ApplicationManifest {
    parseApplicationManifest(
        "[application]\nname = \"Demo\"\nidentifier = \"dev.example.demo\"\n" +
        "version = \"1.0.0\"\npublisher = \"Example\"\n\n" +
        "[harmony]\nsource-roots = [\"src\"]\ntarget-package = \"demo_harmony\"\n" +
        "entry-function = \"${entryFunction}\"\n"
    )
}

@Test
func harmonyStageManifestParsesEntryFunction(): Unit {
    let manifest = stagingManifest("runHarmonyApp")
    @Expect(manifest.harmonyEntryFunction, "runHarmonyApp")
    @Expect(manifest.harmonyTargetPackage, "demo_harmony")
}

@Test
func harmonyStageManifestRejectsUnknownHarmonyKey(): Unit {
    var failed = false
    try {
        let _ = parseApplicationManifest(
            "[application]\nname = \"Demo\"\nidentifier = \"dev.example.demo\"\nversion = \"1.0.0\"\n" +
            "[harmony]\nsource-roots = [\"src\"]\ntarget-package = \"demo_harmony\"\n" +
            "entry-fnction = \"typo\"\n"
        )
    } catch (_: CuicError) {
        failed = true
    }
    @Expect(failed, true)
}

@Test
func harmonyStageBundleNameValidationFollowsHarmonyPattern(): Unit {
    @Expect(harmonyStageBundleNameValid("dev.example.demo"), true)
    @Expect(harmonyStageBundleNameValid("dev.example.demo2"), true)
    @Expect(harmonyStageBundleNameValid("dev.example.harmony_min"), true)
    @Expect(harmonyStageBundleNameValid("dev.example"), false)
    @Expect(harmonyStageBundleNameValid("dev.example.harmony-min"), false)
    @Expect(harmonyStageBundleNameValid("dev..demo"), false)
    @Expect(harmonyStageBundleNameValid(""), false)
}

@Test
func harmonyStageEntryGlueCallsDeclaredEntryFunction(): Unit {
    let glue = harmonyStageEntryGlue(stagingManifest("runHarmonyApp"))
    @Expect(glue.contains("package demo_harmony"), true)
    @Expect(glue.contains("runHarmonyApp(width, height, scale)"), true)
    @Expect(glue.contains("JSModule.registerModule"), true)
    @Expect(glue.contains("exports[\"startApp\"]"), true)
}

@Test
func harmonyStageCjpmTomlDeclaresOhosTargetAndDependencies(): Unit {
    let toml = harmonyStageCjpmToml(stagingManifest("runHarmonyApp"),
        "/framework/CangHui", "/toolchain/cangjie")
    @Expect(toml.contains("name = \"demo_harmony\""), true)
    @Expect(toml.contains("output-type = \"dynamic\""), true)
    @Expect(toml.contains("chui = { path = \"/framework/CangHui\" }"), true)
    @Expect(toml.contains("[target.aarch64-linux-ohos]"), true)
    @Expect(toml.contains("--sysroot"), true)
    @Expect(toml.contains("[target.aarch64-linux-ohos.bin-dependencies]"), true)
    @Expect(toml.contains("/toolchain/cangjie/api/lib/linux_ohos_aarch64_cjnative/ohos"), true)
}

@Test
func harmonyStagePageImportsGeneratedLibrary(): Unit {
    let page = harmonyStagePage("libdemo_harmony.so")
    @Expect(page.contains("import { startApp } from 'libdemo_harmony.so';"), true)
    @Expect(page.contains("@Entry"), true)
    @Expect(page.contains("startApp('960', '640', '1.0')"), true)
    @Expect(page.contains("libraryname: 'canghui_surface_bridge'"), true)
    @Expect(page.contains("type: XComponentType.SURFACE"), true)
    // ArkTS requires an @Entry build() to have exactly one container root.
    @Expect(page.contains("Stack() {"), true)
    // The bridge is loaded by ArkUI through `libraryname`; the page must not
    // import it (a NAPI module has no ES exports) and must not carry an
    // XComponentController that duplicates the native surface bookkeeping.
    @Expect(page.contains("import { attachSurface"), false)
    @Expect(page.contains("XComponentController"), false)
}

@Test
func harmonyStageBridgeUsesProviderExportedSurfaceAbi(): Unit {
    let source = harmonyStageBridgeSource(HarmonyFrameRate(0, 0, 0))
    // Only these four entry points exist in the provider pack.
    @Expect(source.contains("CangHUI_OHOS_SurfacePublish("), true)
    @Expect(source.contains("CangHUI_OHOS_SurfaceClear("), true)
    @Expect(source.contains("CangHUI_OHOS_SurfaceAttached("), true)
    @Expect(source.contains("extern \"C\" {"), true)
    // The unexported names that broke the earlier link must be gone.
    @Expect(source.contains("canghui_harmony_surface_attach"), false)
    @Expect(source.contains("canghui_harmony_surface_resize"), false)
    @Expect(source.contains("canghui_harmony_surface_detach"), false)
    // The surface must reach native code through the XComponent NDK callback.
    @Expect(source.contains("OH_NATIVE_XCOMPONENT_OBJ"), true)
    @Expect(source.contains("OH_NativeXComponent_RegisterCallback"), true)
    @Expect(source.contains("OH_NativeXComponent_GetXComponentSize"), true)
    @Expect(source.contains(".nm_modname = \"canghui_surface_bridge\""), true)
}

@Test
func harmonyStageCMakeLinksProviderSurfaceAndNdk(): Unit {
    let cmake = harmonyStageCMake()
    @Expect(cmake.contains("CangHuiProviderConfig.cmake"), true)
    @Expect(cmake.contains("CangHui::NativeSurface"), true)
    @Expect(cmake.contains("ace_napi.z"), true)
    @Expect(cmake.contains("ace_ndk.z"), true)
    @Expect(cmake.contains("CANGHUI_HARMONY_PROVIDER_INCLUDE_DIR"), true)
    @Expect(cmake.contains("native_window"), false)
}

@Test
func harmonyStageRootProfileAndModuleJsonAreValidShapes(): Unit {
    let profile = harmonyStageRootBuildProfile()
    @Expect(profile.contains("\"name\": \"entry\""), true)
    @Expect(profile.contains("\"srcPath\": \"./entry\""), true)
    let module = harmonyStageModuleJson(stagingManifest("runHarmonyApp"))
    @Expect(module.contains("\"mainElement\": \"EntryAbility\""), true)
    @Expect(module.contains("pages/Index"), false)
    @Expect(module.contains("$profile:main_pages"), true)
}

@Test
func harmonyStagePngPlaceholderIsAValidPngHeader(): Unit {
    let bytes = harmonyStagePngBytes()
    @Expect(bytes.size, Int64(67))
    @Expect(bytes[0], UInt8(137))
    @Expect(bytes[1], UInt8(80))
    @Expect(bytes[2], UInt8(78))
    @Expect(bytes[3], UInt8(71))
}

@Test
func harmonyStageCleanupRemovesStaleEntries(): Unit {
    let root = "/tmp/cuic-harmony-stage-cleanup"
    resetHarmonyStageDirectory(root)
    writeHarmonyStageText(joinPath(root, "stale/leftover.txt"), "stale")
    @Expect(Directory.readFrom(root).size > 0, true)
    resetHarmonyStageDirectory(root)
    @Expect(exists(root), true)
    @Expect(Directory.readFrom(root).isEmpty(), true)
    removeIfExists(joinPath(root, "stale/leftover.txt"))
    resetHarmonyStageDirectory(root)
}

@Test
func harmonyStageSignModeValidationRejectsUnknownModes(): Unit {
    @Expect(harmonyStageSignModeValid("none"), true)
    @Expect(harmonyStageSignModeValid("debug"), true)
    @Expect(harmonyStageSignModeValid("material"), true)
    @Expect(harmonyStageSignModeValid("release"), false)
    @Expect(harmonyStageSignModeValid(""), false)
    @Expect(harmonyStageSignModeValid("NONE"), false)
}

@Test
func harmonyStageReceiptCarriesRequiredFields(): Unit {
    let root = "/tmp/cuic-harmony-stage-receipt"
    resetHarmonyStageDirectory(root)
    let library = joinPath(root, "libdemo.so")
    let hap = joinPath(root, "demo-0.1.0-arm64-v8a-unsigned.hap")
    writeHarmonyStageText(library, "elf")
    writeHarmonyStageText(hap, "hap")
    let closure = HarmonyStageClosure(["\"libc.so:system\""],
        [HarmonyStageDependency("libSDL3.so", joinPath(root, "libSDL3.so"))], [])
    let receipt = harmonyStageReceipt(stagingManifest("runHarmonyApp"), "/project", root,
        "/toolchain", "/provider", "/project/.canghui/generated/harmony/cangjie/src",
        ["views.cj"], library, hap, "/project/.canghui/generated/harmony/projection.json",
        closure, "Cangjie Compiler: 1.1.3", ["\"module.json:ok\""],
        "app_check_tool: pass (1 B)", "none", hap, "/project", "/deveco", "arm64-v8a")
    @Expect(receipt.contains("\"protocol\": \"canghui.harmony-stage/v1\""), true)
    @Expect(receipt.contains("\"entryFunction\": \"runHarmonyApp\""), true)
    @Expect(receipt.contains("\"compilerVersion\": \"Cangjie Compiler: 1.1.3\""), true)
    @Expect(receipt.contains("\"cangjieLibrarySha256\""), true)
    @Expect(receipt.contains("\"nativeClosure\""), true)
    @Expect(receipt.contains("\"readback\": [\"module.json:ok\"]"), true)
    @Expect(receipt.contains("\"appCheck\""), true)
    @Expect(receipt.contains("\"signMode\": \"none\""), true)
    @Expect(receipt.contains("\"shippedArtifact\""), true)
    // Provenance the ticket asks for on every receipt, not just on the HAP bytes.
    @Expect(receipt.contains("\"frameworkCommit\""), true)
    @Expect(receipt.contains("\"providerCommit\""), true)
    @Expect(receipt.contains("\"providerDigest\""), true)
    @Expect(receipt.contains("\"targetAbi\": \"arm64-v8a\""), true)
    @Expect(receipt.contains("\"toolVersions\": {\"cangjie\""), true)
    @Expect(receipt.contains("\"hapSha256\""), true)
    @Expect(receipt.contains("\"hapBytes\""), true)
    resetHarmonyStageDirectory(root)
}

@Test
func harmonyStageProviderDigestSkipsSourceDigests(): Unit {
    let root = "/tmp/cuic-harmony-stage-provider-digest"
    resetHarmonyStageDirectory(root)
    let receipt = joinPath(root, "projection-receipt.json")
    writeHarmonyStageText(receipt, "{\n  \"protocol\": \"canghui.harmony-projection/v1\",\n" +
        "  \"sources\": [{\"path\": \"src/entry.cj\", \"digest\": \"chui-harmony-v1:811:1458991047\"}],\n" +
        "  \"provider\": {\n    \"schema\": \"canghui.harmony-provider/v1\",\n" +
        "    \"digest\": \"chui-harmony-v1:653:1670360006\"\n  }\n}\n")
    @Expect(harmonyStageProjectionProviderDigest(receipt), "chui-harmony-v1:653:1670360006")
    resetHarmonyStageDirectory(root)
}

@Test
func harmonyStageToolVersionDegradesInsteadOfFailing(): Unit {
    @Expect(harmonyStageToolVersion("/nonexistent/bin/tool", ["--version"]), "unavailable")
}

@Test
func harmonyStageFrameRateAcceptsSingleValueWithSixtyFloor(): Unit {
    let high = parseHarmonyFrameRate("120")
    @Expect(high.min, 60)
    @Expect(high.max, 120)
    @Expect(high.expected, 120)
    let low = parseHarmonyFrameRate("30")
    @Expect(low.min, 30)
    @Expect(low.max, 30)
    @Expect(low.expected, 30)
    let unset = parseHarmonyFrameRate("   ")
    @Expect(unset.expected, 0)
}

@Test
func harmonyStageFrameRateAcceptsExplicitBand(): Unit {
    let band = parseHarmonyFrameRate("60,120,120")
    @Expect(band.min, 60)
    @Expect(band.max, 120)
    @Expect(band.expected, 120)
}

@Test
func harmonyStageFrameRateRejectsOutOfBandValues(): Unit {
    for (raw in ["0", "abc", "2000", "120,60,120", "60,120", "1,2,3,4"]) {
        var failed = false
        try {
            let _ = parseHarmonyFrameRate(raw)
        } catch (_: CuicError) {
            failed = true
        }
        @Expect(failed, true)
    }
}

@Test
func harmonyStageBridgeBakesOnlyConfiguredFrameRate(): Unit {
    let unset = harmonyStageBridgeSource(HarmonyFrameRate(0, 0, 0))
    @Expect(unset.contains("int32_t gRateExpected = 0;"), true)
    @Expect(unset.contains("void ApplyExpectedFrameRate()"), true)
    let configured = harmonyStageBridgeSource(HarmonyFrameRate(60, 120, 120))
    @Expect(configured.contains("int32_t gRateExpected = 120;"), true)
    @Expect(configured.contains("OH_NativeXComponent_SetExpectedFrameRateRange"), true)
    @Expect(configured.contains("CangHUI_OHOS_SetExpectedFrameRateRange"), true)
}

@Test
func harmonyStageManifestParsesExpectedFrameRate(): Unit {
    let manifest = parseApplicationManifest(
        "[application]\nname = \"Demo\"\nidentifier = \"dev.example.demo\"\n" +
        "version = \"1.0.0\"\npublisher = \"Example\"\n\n" +
        "[harmony]\nsource-roots = [\"src\"]\ntarget-package = \"demo_harmony\"\n" +
        "expected-frame-rate = \"60,120,120\"\n"
    )
    @Expect(manifest.harmonyExpectedFrameRate, "60,120,120")
}

func restoreHarmonyEnv(name: String, value: Option<String>): Unit {
    if (value.isSome()) {
        setVariable(name, value.getOrThrow())
    } else {
        removeVariable(name)
    }
}

@Test
func harmonyStageToolchainAndProviderRequireConfiguration(): Unit {
    let savedToolchain = getVariable("CANGHUI_OHOS_CANGJIE_HOME")
    let savedProvider = getVariable("CANGHUI_HARMONY_PROVIDER")
    try {
        removeVariable("CANGHUI_OHOS_CANGJIE_HOME")
        removeVariable("CANGHUI_HARMONY_PROVIDER")
        var toolchainFailed = false
        try {
            let _ = harmonyStageToolchain()
        } catch (_: CuicError) {
            toolchainFailed = true
        }
        @Expect(toolchainFailed, true)
        var providerFailed = false
        try {
            let _ = harmonyStageProvider()
        } catch (_: CuicError) {
            providerFailed = true
        }
        @Expect(providerFailed, true)
        setVariable("CANGHUI_OHOS_CANGJIE_HOME", "/tmp/ohos-toolchain")
        setVariable("CANGHUI_HARMONY_PROVIDER", "/tmp/harmony-provider")
        @Expect(harmonyStageToolchain(), "/tmp/ohos-toolchain")
        @Expect(harmonyStageProvider(), "/tmp/harmony-provider")
    } finally {
        restoreHarmonyEnv("CANGHUI_OHOS_CANGJIE_HOME", savedToolchain)
        restoreHarmonyEnv("CANGHUI_HARMONY_PROVIDER", savedProvider)
    }
}

@Test
func harmonyStageDevEcoPrefersEnvironment(): Unit {
    let saved = getVariable("CANGHUI_DEVECO_HOME")
    try {
        setVariable("CANGHUI_DEVECO_HOME", "/tmp/deveco")
        @Expect(harmonyStageDevEco(), "/tmp/deveco")
        removeVariable("CANGHUI_DEVECO_HOME")
        @Expect(harmonyStageDevEco(), HARMONY_STAGE_DEFAULT_DEVECO)
    } finally {
        restoreHarmonyEnv("CANGHUI_DEVECO_HOME", saved)
    }
}
