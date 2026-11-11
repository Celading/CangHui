package cuic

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
    let hap = joinPath(root, "demo.hap")
    writeHarmonyStageText(library, "elf")
    writeHarmonyStageText(hap, "hap")
    let closure = HarmonyStageClosure(["\"libc.so:system\""],
        [HarmonyStageDependency("libSDL3.so", joinPath(root, "libSDL3.so"))], [])
    let receipt = harmonyStageReceipt(stagingManifest("runHarmonyApp"), "/project", root,
        "/toolchain", "/provider", "/project/.canghui/generated/harmony/cangjie/src",
        ["views.cj"], library, hap, "/project/.canghui/generated/harmony/projection.json",
        closure, "Cangjie Compiler: 1.1.3", ["\"module.json:ok\""],
        "app_check_tool: pass (1 B)", "none", hap)
    @Expect(receipt.contains("\"protocol\": \"canghui.harmony-stage/v1\""), true)
    @Expect(receipt.contains("\"entryFunction\": \"runHarmonyApp\""), true)
    @Expect(receipt.contains("\"compilerVersion\": \"Cangjie Compiler: 1.1.3\""), true)
    @Expect(receipt.contains("\"cangjieLibrarySha256\""), true)
    @Expect(receipt.contains("\"nativeClosure\""), true)
    @Expect(receipt.contains("\"readback\": [\"module.json:ok\"]"), true)
    @Expect(receipt.contains("\"appCheck\""), true)
    @Expect(receipt.contains("\"signMode\": \"none\""), true)
    @Expect(receipt.contains("\"shippedArtifact\""), true)
    resetHarmonyStageDirectory(root)
}
