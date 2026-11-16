package cuic

import std.collection.ArrayList
import std.convert.*
import std.env.getVariable
import std.fs.{Directory, File, Path, exists}
import std.process.{ProcessRedirect, executeWithOutput}

let HARMONY_STAGE_PROTOCOL = "canghui.harmony-stage/v1"
let HARMONY_STAGE_DEFAULT_DEVECO = "/Applications/DevTools/DevEco-Studio.app/Contents"

/**
 * Reads one optional environment value, returning "" when it is unset.
 */
func harmonyStageEnv(name: String): String {
    let value = getVariable(name)
    if (value.isSome()) { return value.getOrThrow() }
    ""
}

/**
 * Options for `cuic stage harmony`.
 *
 * Staging is the half `cuic package harmony` does not own: it materializes the
 * consumer projection, compiles the product Cangjie sources for
 * `aarch64-linux-ohos` with the OHOS-capable Cangjie toolchain, generates a
 * disposable hvigor project (ArkTS shell + resources + the prebuilt Cangjie
 * library), and runs hvigor for ArkTS compilation and HAP packing.
 */
struct HarmonyStageOptions {
    var project: String = ""
    var output: String = ""
    var toolchain: String = ""
    var provider: String = ""
    var devEco: String = ""
    var signMode: String = "none"
    var materialFile: String = ""
    var deviceId: String = ""
    var json: Bool = false
}

func harmonyStageCommand(args: Array<String>, start: Int64, framework: String): Int64 {
    let options = parseHarmonyStageOptions(args, start)
    let project = if (options.project.size == 0) { resolveProject("", "") }
        else { resolveProject(options.project, "") }
    let manifest = loadApplicationManifest(project)
    validateHarmonyProjectionManifest(manifest, project)
    if (manifest.harmonyEntryFunction.isEmpty()) {
        throw CuicError("harmony.entry-function is required for staging; declare the product " +
            "function the generated ArkTS host starts, e.g. entry-function = \"runHarmonyApp\"")
    }
    if (!harmonyStageBundleNameValid(manifest.identifier)) {
        throw CuicError("application.identifier is not a valid HarmonyOS bundle name: " +
            "${manifest.identifier} (at least three dot-separated [A-Za-z0-9_] segments, no hyphen)")
    }
    if (!isApplicationIdentifier(manifest.harmonyEntryFunction)) {
        throw CuicError("harmony.entry-function must be a safe Cangjie identifier")
    }
    let staging = if (options.output.size == 0) { joinPath(project, "dist/harmony") }
        else { absoluteHarmonyPath(project, options.output) }
    let toolchain = if (options.toolchain.size == 0) { harmonyStageToolchain() } else { options.toolchain }
    let provider = if (options.provider.size == 0) { harmonyStageProvider() } else { options.provider }
    let devEco = if (options.devEco.size == 0) { harmonyStageDevEco() } else { options.devEco }
    validateHarmonyStageInputs(toolchain, provider, devEco)
    if (!harmonyStageSignModeValid(options.signMode)) {
        throw CuicError("--sign must be one of none|debug|material, got '${options.signMode}'")
    }
    if (options.signMode == "material" && options.materialFile.isEmpty()) {
        throw CuicError("--sign material requires --material <file>")
    }

    // 1. Materialize the projection (idempotent, receipt-checked by the prepare lane).
    let receiptPath = prepareHarmonyProjection(project, framework, manifest, providerRoot: provider)
    let projection = harmonyProjectionOutput(project, manifest)
    let cangjieSources = joinPath(projection, "cangjie/src")
    let hostTemplates = joinPath(projection, "host")
    if (!exists(cangjieSources) || !exists(hostTemplates)) {
        throw CuicError("projection output is incomplete: ${projection}")
    }

    try {
    // 2. Disposable Cangjie module that compiles the product for aarch64-linux-ohos.
    let cangjieRoot = joinPath(staging, "cangjie")
    resetHarmonyStageDirectory(cangjieRoot)
    let sourceNames = copyHarmonyStageTree(cangjieSources, joinPath(cangjieRoot, "src"))
    writeHarmonyStageText(joinPath(cangjieRoot, "cjpm.toml"),
        harmonyStageCjpmToml(manifest, framework, toolchain))
    writeHarmonyStageText(joinPath(cangjieRoot, "src/canghui_stage_entry.cj"),
        harmonyStageEntryGlue(manifest))
    let (compileCode, _, compileError) = harmonyStageCangjie(cangjieRoot, toolchain, provider, devEco)
    if (compileCode != 0) {
        throw CuicError("Cangjie staging compile failed (exit ${compileCode})\n${compileError}")
    }
    let library = harmonyStageLibraryPath(cangjieRoot, manifest)
    if (!exists(library)) {
        throw CuicError("Cangjie staging produced no shared library at ${library}")
    }

    // 3. Resolve the native closure the shared library needs on device.
    let closure = harmonyStageNativeClosure(library, provider, toolchain, devEco)
    let compilerVersion = harmonyStageCompilerVersion(toolchain)

    // 4. Disposable hvigor project: ArkTS shell, prebuilt Cangjie library and closure.
    let hapRoot = joinPath(staging, "hap")
    resetHarmonyStageDirectory(hapRoot)
    harmonyStageHvigorProject(hapRoot, project, manifest, hostTemplates, library, closure, projection)
    let (packCode, _, packError) = harmonyStageHvigor(hapRoot, devEco)
    if (packCode != 0) {
        throw CuicError("hvigor assembleHap failed (exit ${packCode})\n${packError}")
    }
    let built = harmonyStageBuiltHap(hapRoot)
    let abi = harmonyStageProviderAbi(projection)
    let artifact = joinPath(staging,
        "${manifest.harmonyTargetPackage}-${abi}-unsigned.hap")
    File.writeTo(artifact, File.readFrom(built))

    let readback = harmonyStageReadback(artifact, staging, abi)
    let appCheck = harmonyStageAppCheck(artifact, staging, devEco)
    let signed = harmonyStageSignIfRequested(options, artifact, staging, manifest, abi)
    // `none` ships the unsigned build as-is; copying it to a second `-none.hap`
    // would only duplicate 20 MB under a name no tool consumes.
    let shipped = if (signed.isEmpty()) { artifact }
        else { joinPath(staging, "${manifest.harmonyTargetPackage}-${abi}-${options.signMode}.hap") }
    if (!signed.isEmpty()) { File.writeTo(shipped, File.readFrom(signed)) }

    let receiptFile = joinPath(staging, "harmony-stage-receipt.json")
    let projectionReceiptPath = joinPath(projection, "canghui-harmony-projection-receipt.json")
    let receipt = harmonyStageReceipt(manifest, project, staging, toolchain, provider,
        cangjieSources, sourceNames, library, artifact, projectionReceiptPath, closure, compilerVersion,
        readback, appCheck, options.signMode, shipped, framework, devEco, abi)
    writeHarmonyStageText(receiptFile, receipt)
    if (options.json) {
        println(receipt)
    } else {
        println("Harmony staging complete (${HARMONY_STAGE_PROTOCOL})")
        println("Cangjie library: ${library}")
        println("Unsigned HAP: ${artifact}")
        println("Receipt: ${receiptFile}")
    }
    } catch (error: Exception) {
        let (_, _, _) = executeWithOutput("/bin/rm", ["-rf", staging],
            stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
        throw error
    }
    0
}

func parseHarmonyStageOptions(args: Array<String>, start: Int64): HarmonyStageOptions {
    var options = HarmonyStageOptions()
    var index = start
    while (index < args.size) {
        let arg = args[index]
        if (arg == "--out" || arg == "--toolchain" || arg == "--provider" || arg == "--deveco" ||
            arg == "--sign" || arg == "--material" || arg == "--device") {
            if (index + 1 >= args.size) { throw CuicError("${arg} requires a value") }
            let value = args[index + 1]
            if (arg == "--out") { options.output = value }
            else if (arg == "--toolchain") { options.toolchain = value }
            else if (arg == "--provider") { options.provider = value }
            else if (arg == "--sign") { options.signMode = value }
            else if (arg == "--material") { options.materialFile = value }
            else if (arg == "--device") { options.deviceId = value }
            else { options.devEco = value }
            index += 2
            continue
        }
        if (arg == "--json") { options.json = true; index += 1; continue }
        if (startsWithText(arg, "-")) { throw CuicError("unsupported stage option '${arg}'") }
        if (!options.project.isEmpty()) { throw CuicError("stage accepts at most one project path") }
        options.project = arg
        index += 1
    }
    options
}

func harmonyStageBundleNameValid(identifier: String): Bool {
    let segments = identifier.split(".")
    if (segments.size < 3) { return false }
    for (segment in segments) {
        if (segment.isEmpty()) { return false }
        for (ch in segment.toRuneArray()) {
            let ok = (ch >= r'a' && ch <= r'z') || (ch >= r'A' && ch <= r'Z') ||
                (ch >= r'0' && ch <= r'9') || ch == r'_'
            if (!ok) { return false }
        }
    }
    true
}

func harmonyStageCompilerVersion(toolchain: String): String {
    let cjc = joinPath(toolchain, "build-tools/bin/cjc")
    let (code, out, _) = executeWithOutput(cjc, ["--version"],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) { return "unavailable" }
    let text = String.fromUtf8(out).replace("\n", " ").trimAscii()
    text
}

func harmonyStageToolchain(): String {
    let configured = harmonyStageEnv("CANGHUI_OHOS_CANGJIE_HOME")
    if (!configured.isEmpty()) { return configured }
    throw CuicError("--toolchain is required: set CANGHUI_OHOS_CANGJIE_HOME " +
        "or pass --toolchain <dir>")
}

func harmonyStageProvider(): String {
    let configured = harmonyStageEnv("CANGHUI_HARMONY_PROVIDER")
    if (!configured.isEmpty()) { return configured }
    throw CuicError("--provider is required: set CANGHUI_HARMONY_PROVIDER " +
        "or pass --provider <dir>")
}

func harmonyStageDevEco(): String {
    let configured = harmonyStageEnv("CANGHUI_DEVECO_HOME")
    if (!configured.isEmpty()) { return configured }
    HARMONY_STAGE_DEFAULT_DEVECO
}

func validateHarmonyStageInputs(toolchain: String, provider: String, devEco: String): Unit {
    if (!exists(joinPath(toolchain, "build-tools/tools/bin/cjpm"))) {
        throw CuicError("OHOS-capable Cangjie toolchain not found: ${toolchain} " +
            "(expected build-tools/tools/bin/cjpm; set CANGHUI_OHOS_CANGJIE_HOME)")
    }
    if (!exists(joinPath(provider, "sdl/.sdl3-ohos"))) {
        throw CuicError("Harmony provider pack not prepared: ${provider}/sdl/.sdl3-ohos " +
            "(set CANGHUI_HARMONY_PROVIDER)")
    }
    if (!exists(joinPath(devEco, "tools/hvigor/bin/hvigorw"))) {
        throw CuicError("hvigor not found under ${devEco}")
    }
    if (!exists(joinPath(devEco, "sdk/default/openharmony/native/sysroot"))) {
        throw CuicError("OpenHarmony native sysroot not found under ${devEco}/sdk/default")
    }
}

func resetHarmonyStageDirectory(path: String): Unit {
    if (exists(path)) {
        // Disposable staging directory: always start clean so a failed run cannot
        // leave a half-built project behind.
        let (code, _, err) = executeWithOutput("/bin/rm", ["-rf", path],
            stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
        if (code != 0) { throw CuicError("cannot reset staging directory ${path}: ${err}") }
    }
    Directory.create(path, recursive: true)
}

func copyHarmonyStageTree(source: String, target: String): Array<String> {
    Directory.create(target, recursive: true)
    let names = ArrayList<String>()
    for (entry in Directory.readFrom(source)) {
        if (entry.isDirectory()) { continue }
        if (!entry.name.endsWith(".cj")) { continue }
        File.writeTo(joinPath(target, entry.name),
            File.readFrom(joinPath(source, entry.name)))
        names.add(entry.name)
    }
    names.toArray()
}

func writeHarmonyStageText(path: String, text: String): Unit {
    let parent = dirnameOf(path)
    if (!parent.isEmpty() && !exists(parent)) { Directory.create(parent, recursive: true) }
    File.writeTo(path, text.toArray())
}

func harmonyStageCjpmToml(manifest: ApplicationManifest, framework: String, toolchain: String): String {
    let providerLibs = joinPath(toolchain, "api/lib/linux_ohos_aarch64_cjnative/ohos")
    let targetOptions = "-B \\\"\${DEVECO_CANGJIE_HOME}/build-tools/third_party/llvm/bin\\\" " +
        "-B \\\"\${DEVECO_OH_NATIVE_HOME}/sysroot/usr/lib/aarch64-linux-ohos\\\" " +
        "-L \\\"\${DEVECO_OH_NATIVE_HOME}/sysroot/usr/lib/aarch64-linux-ohos\\\" " +
        "-L \\\"\${DEVECO_OH_NATIVE_HOME}/llvm/lib/clang/15.0.4/lib/aarch64-linux-ohos\\\" " +
        "-L \\\"\${DEVECO_OH_NATIVE_HOME}/llvm/lib/aarch64-linux-ohos\\\" " +
        "--sysroot \\\"\${DEVECO_OH_NATIVE_HOME}/sysroot\\\""
    "[package]\n" +
    "cjc-version = \"1.0.5\"\n" +
    "name = \"${manifest.harmonyTargetPackage}\"\n" +
    "version = \"${manifest.version}\"\n" +
    "output-type = \"dynamic\"\n" +
    "src-dir = \"./src\"\n" +
    "description = \"CangHui Harmony staging module\"\n\n" +
    "[dependencies]\n" +
    "chui = { path = \"${framework}\" }\n\n" +
    "[target.aarch64-linux-ohos]\n" +
    "compile-option = \"${targetOptions}\"\n\n" +
    "[target.aarch64-linux-ohos.bin-dependencies]\n" +
    "path-option = [\"${providerLibs}\"]\n" +
    "package-option = {}\n"
}

func harmonyStageEntryGlue(manifest: ApplicationManifest): String {
    "package ${manifest.harmonyTargetPackage}\n\n" +
    "// Generated by `cuic stage harmony`. Bridges the ArkTS host to the product\n" +
    "// entry function declared as harmony.entry-function.\n" +
    "import ohos.ark_interop.{JSModule, JSContext, JSCallInfo, JSValue}\n" +
    "import std.convert.*\n\n" +
    "const STAGING_ENTRY_FUNCTION = \"${manifest.harmonyEntryFunction}\"\n\n" +
    "func startApp(runtime: JSContext, callInfo: JSCallInfo): JSValue {\n" +
    "    let width = Int32.parse(callInfo[0].toString())\n" +
    "    let height = Int32.parse(callInfo[1].toString())\n" +
    "    let scale = Float32.parse(callInfo[2].toString())\n" +
    "    ${manifest.harmonyEntryFunction}(width, height, scale)\n" +
    "    runtime.string(\"started\").toJSValue()\n" +
    "}\n\n" +
    "let EXPORT_MODULE = JSModule.registerModule {\n" +
    "    runtime, exports =>\n" +
    "        exports[\"startApp\"] = runtime.function(startApp).toJSValue()\n" +
    "}\n"
}

func harmonyStageCangjie(root: String, toolchain: String, provider: String,
    devEco: String): (Int64, String, String) {
    let cangjieHome = joinPath(toolchain, "build-tools")
    let cangjieBin = joinPath(toolchain, "build-tools/bin")
    let ohNative = joinPath(devEco, "sdk/default/openharmony/native")
    let cjpm = joinPath(toolchain, "build-tools/tools/bin/cjpm")
    let targetDir = joinPath(root, "target")
    let environment = ArrayList<String>()
    environment.add("CANGJIE_HOME=${cangjieHome}")
    environment.add("PATH=${cangjieBin}:/usr/bin:/bin:/usr/sbin:/sbin")
    environment.add("DEVECO_CANGJIE_HOME=${toolchain}")
    environment.add("DEVECO_OH_NATIVE_HOME=${ohNative}")
    environment.add("CANGHUI_HARMONY_PROVIDER=${provider}")
    // `cjpm build` also links the host-side dynamic artefacts it walks in the
    // dependency closure; without the macOS SDK those links fail with
    // "library not found for -lSystem" before cross-compilation starts.
    let sdkRoot = harmonyStageSdkRoot()
    if (!sdkRoot.isEmpty()) { environment.add("SDKROOT=${sdkRoot}") }
    environment.add(cjpm)
    environment.add("build")
    // Serial jobs: cjpm's parallel `--scan-dependency` phase deadlocks on
    // this framework (two scans blocked on full pipes, 2026-11-12).
    environment.add("-j")
    environment.add("1")
    environment.add("--target")
    environment.add("aarch64-linux-ohos")
    environment.add("--target-dir")
    environment.add(targetDir)
    let (code, out, err) = executeWithOutput("/usr/bin/env", environment.toArray(),
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe,
        workingDirectory: Some(Path(root)))
    (code, String.fromUtf8(out), String.fromUtf8(err))
}

func harmonyStageSdkRoot(): String {
    let configured = getVariable("SDKROOT")
    if (configured.isSome() && !configured.getOrThrow().isEmpty()) { return configured.getOrThrow() }
    try {
        let (code, out, _) = executeWithOutput("/usr/bin/xcrun", ["--show-sdk-path"],
            stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
        if (code != 0) { return "" }
        trimAscii(String.fromUtf8(out))
    } catch (_: Exception) {
        ""  // not macOS: nothing to inject
    }
}

func harmonyStageLibraryPath(root: String, manifest: ApplicationManifest): String {
    joinPath(root, "target/aarch64-linux-ohos/release/${manifest.harmonyTargetPackage}/" +
        "lib${manifest.harmonyTargetPackage}.so")
}

func harmonyStageHvigorProject(root: String, project: String, manifest: ApplicationManifest,
    hostTemplates: String, library: String, closure: HarmonyStageClosure,
    projection: String): Unit {
    let appJson = "{\n  \"app\": {\n    \"bundleName\": \"${manifest.identifier}\",\n" +
        "    \"vendor\": \"${manifest.publisher}\",\n    \"versionCode\": 1000000,\n" +
        "    \"versionName\": \"${manifest.version}\",\n" +
        "    \"icon\": \"\$media:app_icon\",\n    \"label\": \"\$string:app_name\"\n  }\n}\n"
    writeHarmonyStageText(joinPath(root, "AppScope/app.json5"), appJson)
    writeHarmonyStageText(joinPath(root, "AppScope/resources/base/element/string.json"),
        "{\"string\":[{\"name\":\"app_name\",\"value\":\"${manifest.name}\"}]}")
    writeHarmonyStageBinary(joinPath(root, "AppScope/resources/base/media/app_icon.png"),
        harmonyStagePngBytes())
    writeHarmonyStageText(joinPath(root, "build-profile.json5"), harmonyStageRootBuildProfile())
    writeHarmonyStageText(joinPath(root, "hvigorfile.ts"),
        "import { appTasks } from '@ohos/hvigor-ohos-plugin';\n" +
        "export default { system: appTasks, plugins: [] }\n")
    writeHarmonyStageText(joinPath(root, "oh-package.json5"),
        "{\n  \"modelVersion\": \"6.1.0\",\n  \"description\": \"${manifest.name}\",\n" +
        "  \"dependencies\": {}\n}\n")
    writeHarmonyStageText(joinPath(root, "hvigor/hvigor-config.json5"),
        "{\n  \"modelVersion\": \"6.1.0\",\n  \"dependencies\": {},\n  \"execution\": {},\n" +
        "  \"logging\": {},\n  \"debugging\": {},\n  \"nodeOptions\": {}\n}\n")

    let entry = joinPath(root, "entry")
    writeHarmonyStageText(joinPath(entry, "build-profile.json5"),
        "{\n  \"apiType\": \"stageMode\",\n  \"buildOption\": {\n" +
        "    \"externalNativeOptions\": {\n      \"path\": \"./src/main/cpp/CMakeLists.txt\",\n" +
        "      \"abiFilters\": [\"arm64-v8a\"],\n      \"cppFlags\": \"\"\n    }\n  },\n" +
        "  \"targets\": [{ \"name\": \"default\" }]\n}\n")
    writeHarmonyStageText(joinPath(entry, "hvigorfile.ts"),
        "import { hapTasks } from '@ohos/hvigor-ohos-plugin';\n" +
        "export default { system: hapTasks, plugins: [] }\n")
    writeHarmonyStageText(joinPath(entry, "oh-package.json5"),
        "{\n  \"name\": \"entry\",\n  \"version\": \"1.0.0\",\n  \"main\": \"\",\n" +
        "  \"dependencies\": {}\n}\n")
    writeHarmonyStageText(joinPath(entry, "src/main/module.json5"),
        harmonyStageModuleJson(manifest))
    writeHarmonyStageText(joinPath(entry, "src/main/resources/base/element/string.json"),
        "{\"string\":[{\"name\":\"module_desc\",\"value\":\"${manifest.name}\"}," +
        "{\"name\":\"app_name\",\"value\":\"${manifest.name}\"}]}")
    writeHarmonyStageText(joinPath(entry, "src/main/resources/base/element/color.json"),
        "{\"color\":[{\"name\":\"start_window_background\",\"value\":\"#FFFFFF\"}]}")
    writeHarmonyStageText(joinPath(entry, "src/main/resources/base/profile/main_pages.json"),
        "{\"src\":[\"pages/Index\"]}")
    writeHarmonyStageBinary(joinPath(entry, "src/main/resources/base/media/app_icon.png"),
        harmonyStagePngBytes())
    let libraryName = "lib${manifest.harmonyTargetPackage}.so"
    writeHarmonyStageText(joinPath(entry, "src/main/ets/pages/Index.ets"),
        harmonyStagePage(libraryName))
    writeHarmonyStageText(joinPath(entry, "src/main/ets/entryability/EntryAbility.ets"),
        harmonyStageEntryAbility())
    // Copy the generated host templates next to the page (the ArkTS-side contract).
    for (name in ["CangHuiHost.ets", "CangHuiTextInputHost.ets", "CangHuiAbilityHost.ets"]) {
        let source = joinPath(hostTemplates, name)
        if (!exists(source)) { throw CuicError("projection host template missing: ${source}") }
        writeHarmonyStageBinary(joinPath(entry, "src/main/ets/host/${name}"),
            File.readFrom(source))
    }
    harmonyStageNativeBridge(entry, projection, parseHarmonyFrameRate(manifest.harmonyExpectedFrameRate))
    writeHarmonyStageBinary(joinPath(entry, "libs/arm64-v8a/${libraryName}"),
        File.readFrom(library))
    for (dependency in closure.bundled) {
        writeHarmonyStageBinary(joinPath(entry, "libs/arm64-v8a/${dependency.name}"),
            File.readFrom(dependency.path))
    }
}

func harmonyStageRootBuildProfile(): String {
    "{\n  \"app\": {\n    \"products\": [\n      {\n        \"name\": \"default\",\n" +
    "        \"targetSdkVersion\": \"6.1.0(23)\",\n" +
    "        \"compatibleSdkVersion\": \"6.0.2(22)\",\n" +
    "        \"runtimeOS\": \"HarmonyOS\",\n" +
    "        \"buildOption\": { \"strictMode\": { \"useNormalizedOHMUrl\": true } }\n      }\n    ],\n" +
    "    \"buildModeSet\": [{ \"name\": \"debug\" }, { \"name\": \"release\" }]\n  },\n" +
    "  \"modules\": [\n    {\n      \"name\": \"entry\",\n      \"srcPath\": \"./entry\",\n" +
    "      \"targets\": [{ \"name\": \"default\", \"applyToProducts\": [\"default\"] }]\n    }\n  ]\n}\n"
}

func harmonyStageModuleJson(manifest: ApplicationManifest): String {
    "{\n  \"module\": {\n    \"name\": \"entry\",\n    \"type\": \"entry\",\n" +
    "    \"description\": \"\$string:module_desc\",\n" +
    "    \"mainElement\": \"EntryAbility\",\n" +
    "    \"deviceTypes\": [\"phone\", \"tablet\", \"2in1\"],\n" +
    "    \"deliveryWithInstall\": true,\n    \"installationFree\": false,\n" +
    "    \"pages\": \"\$profile:main_pages\",\n" +
    "    \"abilities\": [\n      {\n        \"name\": \"EntryAbility\",\n" +
    "        \"srcEntry\": \"./ets/entryability/EntryAbility.ets\",\n" +
    "        \"description\": \"\$string:module_desc\",\n" +
    "        \"icon\": \"\$media:app_icon\",\n        \"label\": \"\$string:app_name\",\n" +
    "        \"startWindowIcon\": \"\$media:app_icon\",\n" +
    "        \"startWindowBackground\": \"\$color:start_window_background\",\n" +
    "        \"exported\": true,\n        \"skills\": [\n          {\n" +
    "            \"entities\": [\"entity.system.home\"],\n" +
    "            \"actions\": [\"ohos.want.action.home\"]\n          }\n        ]\n      }\n    ]\n  }\n}\n"
}

func harmonyStagePage(libraryName: String): String {
    "// Generated by `cuic stage harmony`. The ArkTS side owns the XComponent host;\n" +
    "// CangHui owns the renderer started through the generated entry glue.\n" +
    "//\n" +
    "// `libraryname` makes ArkUI load `libcanghui_surface_bridge.so` and hand its\n" +
    "// OH_NativeXComponent to the module init, so the bridge publishes the real\n" +
    "// surface with no ArkTS-side surface bookkeeping. The renderer reads the\n" +
    "// authoritative geometry from the provider surface registry after startApp;\n" +
    "// the values below are only the pre-attach fallback.\n" +
    "import { startApp } from '${libraryName}';\n\n" +
    "@Entry\n@Component\nstruct Index {\n" +
    "  build() {\n    Stack() {\n      XComponent({\n        id: 'canghui-surface',\n" +
    "        type: XComponentType.SURFACE,\n        libraryname: 'canghui_surface_bridge'\n      })\n" +
    "        .width('100%')\n        .height('100%')\n" +
    "        .onLoad(() => { startApp('960', '640', '1.0') })\n    }\n" +
    "    .width('100%')\n    .height('100%')\n  }\n}\n"
}

func harmonyStageEntryAbility(): String {
    "import UIAbility from '@ohos.app.ability.UIAbility';\n" +
    "import window from '@ohos.window';\n\n" +
    "export default class EntryAbility extends UIAbility {\n" +
    "  onCreate(): void {}\n" +
    "  onWindowStageCreate(windowStage: window.WindowStage): void {\n" +
    "    windowStage.loadContent('pages/Index');\n  }\n" +
    "  onWindowStageDestroy(): void {}\n  onForeground(): void {}\n" +
    "  onBackground(): void {}\n  onDestroy(): void {}\n}\n"
}

class HarmonyStageDependency {
    let name: String
    let path: String
    init(name: String, path: String) {
        this.name = name
        this.path = path
    }
}

class HarmonyStageClosure {
    let decisions: Array<String>
    let bundled: Array<HarmonyStageDependency>
    let denied: Array<String>
    init(decisions: Array<String>, bundled: Array<HarmonyStageDependency>, denied: Array<String>) {
        this.decisions = decisions
        this.bundled = bundled
        this.denied = denied
    }
}

func harmonyStageSystemLibrary(name: String): Bool {
    if (name.startsWith("libohos.")) { return true }
    match (name) {
        case "libc.so" => true
        case "libm.so" => true
        case "libdl.so" => true
        case "libpthread.so" => true
        case "libz.so" => true
        case "libc++.so" => true
        case "libc++_shared.so" => true
        case _ => false
    }
}

func harmonyStageNeededLibraries(library: String, devEco: String): Array<String> {
    let readelf = joinPath(devEco, "sdk/default/openharmony/native/llvm/bin/llvm-readelf")
    let (code, out, err) = executeWithOutput(readelf, ["-d", library],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) { throw CuicError("llvm-readelf failed on ${library}: ${String.fromUtf8(err)}") }
    let names = ArrayList<String>()
    for (line in String.fromUtf8(out).split("\n")) {
        if (!line.contains("(NEEDED)")) { continue }
        let openOption = line.indexOf("[")
        let closeOption = line.indexOf("]")
        if (openOption.isNone() || closeOption.isNone()) { continue }
        let open = openOption.getOrThrow()
        let close = closeOption.getOrThrow()
        if (close <= open) { continue }
        let name = line[open + 1..close]
        if (!name.isEmpty() && !names.contains(name)) { names.add(name) }
    }
    names.toArray()
}

func harmonyStageNativeClosure(library: String, provider: String, toolchain: String,
    devEco: String): HarmonyStageClosure {
    let providerLibs = joinPath(provider, "sdl/.sdl3-ohos")
    let runtimeLibs = joinPath(toolchain, "build-tools/runtime/lib/linux_ohos_aarch64_cjnative")
    let decisions = ArrayList<String>()
    let bundled = ArrayList<HarmonyStageDependency>()
    let denied = ArrayList<String>()
    for (name in harmonyStageNeededLibraries(library, devEco)) {
        if (harmonyStageSystemLibrary(name)) {
            decisions.add("\"${name}:system\"")
            continue
        }
        let candidates = [joinPath(providerLibs, name), joinPath(runtimeLibs, name)]
        var found = ""
        for (candidate in candidates) {
            if (found.isEmpty() && exists(candidate)) { found = candidate }
        }
        if (found.isEmpty()) {
            decisions.add("\"${name}:denied\"")
            denied.add("\"${name}\"")
        } else {
            decisions.add("\"${name}:bundled\"")
            bundled.add(HarmonyStageDependency(name, found))
        }
    }
    if (!denied.isEmpty()) {
        throw CuicError("native closure unresolved: ${String.join(denied.toArray(), delimiter: ", ")}; " +
            "place the libraries under the provider pack or the toolchain runtime")
    }
    HarmonyStageClosure(decisions.toArray(), bundled.toArray(), denied.toArray())
}


func harmonyStageSignModeValid(mode: String): Bool {
    match (mode) {
        case "none" => true
        case "debug" => true
        case "material" => true
        case _ => false
    }
}

func harmonyStageReadback(hap: String, staging: String, abi: String): Array<String> {
    let directory = joinPath(staging, "readback")
    resetHarmonyStageDirectory(directory)
    let (code, _, err) = executeWithOutput("/usr/bin/unzip",
        ["-o", "-q", hap, "module.json", "resources.index", "pkgContextInfo.json", "pack.info",
         "-d", directory],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) {
        throw CuicError("HAP readback failed (exit ${code}): ${String.fromUtf8(err)}")
    }
    let checks = ArrayList<String>()

    let moduleJson = String.fromUtf8(File.readFrom(joinPath(directory, "module.json")))
    if (!moduleJson.contains("\"mainElement\":\"EntryAbility\"")) {
        throw CuicError("HAP readback: module.json lost mainElement EntryAbility")
    }
    if (!moduleJson.contains("\"pages\":\"$profile:main_pages\"")) {
        throw CuicError("HAP readback: module.json lost the pages profile")
    }
    checks.add("\"module.json:ok\"")

    let index = File.readFrom(joinPath(directory, "resources.index"))
    let magic = [UInt8(82), UInt8(101), UInt8(115), UInt8(116), UInt8(111), UInt8(111), UInt8(108), UInt8(86), UInt8(50)]
    if (index.size <= magic.size) {
        throw CuicError("HAP readback: resources.index is too small (${index.size} B)")
    }
    var magicOk = true
    for (i in 0..magic.size) {
        if (index[i] != magic[i]) { magicOk = false }
    }
    if (!magicOk) { throw CuicError("HAP readback: resources.index has no RestoolV2 header") }
    checks.add("\"resources.index:ok\"")

    let context = String.fromUtf8(File.readFrom(joinPath(directory, "pkgContextInfo.json")))
    if (!context.contains("\"isSO\":true")) {
        throw CuicError("HAP readback: pkgContextInfo.json carries no native entries")
    }
    checks.add("\"pkgContextInfo.json:ok\"")

    let packInfo = String.fromUtf8(File.readFrom(joinPath(directory, "pack.info")))
    if (!packInfo.contains("\"mainAbility\":\"EntryAbility\"")) {
        throw CuicError("HAP readback: pack.info lost mainAbility EntryAbility")
    }
    checks.add("\"pack.info:ok\"")

    // L1 item 5: the ArkTS page names `canghui_surface_bridge` as its XComponent
    // libraryname, so the HAP must actually carry the bridge the CMake build made.
    let entries = harmonyStageHapEntries(hap)
    let bridgeEntry = "libs/${abi}/libcanghui_surface_bridge.so"
    if (!entries.contains(bridgeEntry)) {
        throw CuicError("HAP readback: ${bridgeEntry} is missing; the native surface bridge did not build. " +
            "Entries: ${String.join(entries, delimiter: ", ")}")
    }
    checks.add("\"${bridgeEntry}:ok\"")
    checks.toArray()
}

func harmonyStageHapEntries(hap: String): Array<String> {
    let (code, out, err) = executeWithOutput("/usr/bin/unzip", ["-Z1", hap],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) {
        throw CuicError("HAP entry listing failed (exit ${code}): ${String.fromUtf8(err)}")
    }
    let entries = ArrayList<String>()
    for (line in String.fromUtf8(out).split("\n")) {
        let name = trimAscii(line)
        if (!name.isEmpty()) { entries.add(name) }
    }
    entries.toArray()
}

func harmonyStageAppCheck(hap: String, staging: String, devEco: String): String {
    let jar = joinPath(devEco, "sdk/default/openharmony/toolchains/lib/app_check_tool.jar")
    if (!exists(jar)) { throw CuicError("app_check_tool.jar is missing: ${jar}") }
    let outDirectory = joinPath(staging, "app-check")
    resetHarmonyStageDirectory(outDirectory)
    let (code, out, err) = executeWithOutput(harmonyJavaCommand(),
        ["-jar", jar, "--input", hap, "--out-path", outDirectory,
         "--stat-duplicate", "true", "--stat-suffix", "true", "--stat-file-size", "0"],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) {
        throw CuicError("app_check_tool rejected the HAP (exit ${code}): " +
            "${trimAscii(String.fromUtf8(out) + " " + String.fromUtf8(err))}")
    }
    let statPath = joinPath(outDirectory, "stat.json")
    if (!exists(statPath)) {
        throw CuicError("app_check_tool produced no stat.json under ${outDirectory}")
    }
    "app_check_tool: pass (stat.json ${File.readFrom(statPath).size} B)"
}

func harmonyStageSignIfRequested(options: HarmonyStageOptions, unsigned: String, staging: String,
    manifest: ApplicationManifest, abi: String): String {
    if (options.signMode == "none") { return "" }
    let tools = harmonyPackageToolset()
    let signed = joinPath(staging, "${manifest.harmonyTargetPackage}-${abi}-${options.signMode}.hap")
    if (options.signMode == "debug") {
        signHarmonyPackageWithSdkDebugMaterial(tools, unsigned, signed, manifest.identifier, options.deviceId)
    } else {
        signHarmonyPackageWithMaterial(tools, unsigned, signed, options.materialFile)
    }
    let work = joinPath(staging, ".verify")
    if (!exists(work)) { Directory.create(work, recursive: true) }
    let _ = verifyHarmonyPackageWithSignTool(tools, signed, work)
    signed
}


func harmonyStageEnvValue(path: String, key: String): String {
    if (!exists(path)) { return "" }
    for (line in String.fromUtf8(File.readFrom(path)).split("\n")) {
        let trimmed = trimAscii(line)
        if (trimmed.startsWith("#")) { continue }
        let equals = trimmed.indexOf("=")
        if (equals.isNone()) { continue }
        let position = equals.getOrThrow()
        if (trimmed[0..position] != key) { continue }
        return trimAscii(trimmed[position + 1..])
    }
    ""
}

func harmonyStageProviderAbi(projection: String): String {
    let value = harmonyStageEnvValue(
        joinPath(projection, "native/provider/canghui-harmony-provider.env"), "targetAbi")
    if (value.isEmpty()) { "arm64-v8a" } else { value }
}

func harmonyStageProjectionProviderDigest(receiptPath: String): String {
    if (!exists(receiptPath)) { return "" }
    let text = String.fromUtf8(File.readFrom(receiptPath))
    // Anchor on the `provider` key, then take the `digest` that follows inside
    // it. Searching for the first `"digest"` in the document instead would pick
    // up `sources[].digest` and silently report an input-file digest.
    let anchor = text.indexOf("\"provider\"")
    if (anchor.isNone()) { return "" }
    let tail = text[anchor.getOrThrow()..text.size]
    let key = tail.indexOf("\"digest\"")
    if (key.isNone()) { return "" }
    let afterKey = tail[key.getOrThrow() + 8..tail.size]
    let open = afterKey.indexOf("\"")
    if (open.isNone()) { return "" }
    let begin = open.getOrThrow() + 1
    let rest = afterKey[begin..afterKey.size]
    let end = rest.indexOf("\"")
    if (end.isNone()) { return "" }
    rest[0..end.getOrThrow()]
}

func harmonyStageGitCommit(path: String): String {
    if (!exists(joinPath(path, ".git"))) { return "unavailable" }
    let (code, out, _) = executeWithOutput("git", ["-C", path, "rev-parse", "HEAD"],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) { return "unavailable" }
    let commit = trimAscii(String.fromUtf8(out))
    if (commit.isEmpty()) { return "unavailable" }
    commit
}

func harmonyStageToolVersion(command: String, arguments: Array<String>): String {
    // A missing executable must degrade the receipt, never fail staging: the
    // tool-version block is provenance, not a build input. Bare names come from
    // PATH, so only absolute paths can be checked up front.
    if (command.contains("/") && !exists(command)) { return "unavailable" }
    try {
        let (code, out, err) = executeWithOutput(command, arguments,
            stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
        if (code != 0) { return "unavailable" }
        // Collapse to one line: `java -version` reports on stderr across three
        // lines and the receipt must stay greppable and single-line.
        let text = collapseHarmonyStageWhitespace(
            String.fromUtf8(out) + " " + String.fromUtf8(err))
        if (text.isEmpty()) { return "unavailable" }
        text
    } catch (_: Exception) {
        "unavailable"
    }
}

func collapseHarmonyStageWhitespace(value: String): String {
    let collapsed = StringBuilder()
    var pendingSpace = false
    for (ch in value.toRuneArray()) {
        if (ch == r' ' || ch == r'\t' || ch == r'\n' || ch == r'\r') {
            pendingSpace = collapsed.size > 0
            continue
        }
        if (pendingSpace) { collapsed.append(" "); pendingSpace = false }
        collapsed.append(ch)
    }
    collapsed.toString()
}


func harmonyStageCopyDirectory(source: String, target: String): Unit {
    Directory.create(target, recursive: true)
    for (entry in Directory.readFrom(source)) {
        let from = joinPath(source, entry.name)
        let to = joinPath(target, entry.name)
        if (entry.isDirectory()) { harmonyStageCopyDirectory(from, to) }
        else { writeHarmonyStageBinary(to, File.readFrom(from)) }
    }
}

func harmonyStageNativeBridge(entry: String, projection: String, frameRate: HarmonyFrameRate): Unit {
    let cpp = joinPath(entry, "src/main/cpp")
    harmonyStageCopyDirectory(joinPath(projection, "native/provider/pack"),
        joinPath(cpp, "provider-pack"))
    harmonyStageCopyDirectory(joinPath(projection, "native/include"), joinPath(cpp, "include"))
    writeHarmonyStageText(joinPath(cpp, "CMakeLists.txt"), harmonyStageCMake())
    writeHarmonyStageText(joinPath(cpp, "canghui_surface_bridge.cpp"),
        harmonyStageBridgeSource(frameRate))
}

func harmonyStageCMake(): String {
    "cmake_minimum_required(VERSION 3.5.0)\n" +
    "project(canghui_surface_bridge)\n" +
    "set(CMAKE_CXX_STANDARD 17)\n" +
    "set(CMAKE_CXX_STANDARD_REQUIRED ON)\n" +
    "include(\${CMAKE_CURRENT_SOURCE_DIR}/provider-pack/sdk/CangHuiProviderConfig.cmake)\n" +
    "include_directories(\${CMAKE_CURRENT_SOURCE_DIR}/include)\n" +
    "include_directories(\${CANGHUI_HARMONY_PROVIDER_INCLUDE_DIR})\n" +
    "add_library(canghui_surface_bridge SHARED canghui_surface_bridge.cpp)\n" +
    "target_link_libraries(canghui_surface_bridge PUBLIC\n" +
    "    CangHui::NativeSurface\n    ace_napi.z\n    ace_ndk.z)\n"
}

/**
 * Parsed `[harmony].expected-frame-rate`.
 *
 * Accepts one number (the expected rate; the band still lets the system idle at
 * 60) or an explicit `min,max,expected` triple for "always this rate". Zero
 * means not configured, which leaves the platform default untouched.
 */
struct HarmonyFrameRate {
    let min: Int64
    let max: Int64
    let expected: Int64
    init(min: Int64, max: Int64, expected: Int64) {
        this.min = min; this.max = max; this.expected = expected
    }
}

func parseHarmonyFrameRateValue(raw: String, label: String): Int64 {
    var value: Int64 = 0
    var parsed = true
    try {
        value = Int64.parse(raw.trimAscii())
    } catch (_: Exception) {
        parsed = false
    }
    if (!parsed || value < 1 || value > 1000) {
        throw CuicError("${label} must be an integer frame rate between 1 and 1000, got '${raw}'")
    }
    value
}

func parseHarmonyFrameRate(raw: String): HarmonyFrameRate {
    let text = raw.trimAscii()
    if (text.isEmpty()) { return HarmonyFrameRate(0, 0, 0) }
    let parts = ArrayList<String>()
    var current = ""
    for (ch in text.toRuneArray()) {
        if (UInt32(ch) == UInt32(44)) { // ','
            parts.add(current)
            current = ""
        } else {
            current += ch.toString()
        }
    }
    parts.add(current)
    if (parts.size == 1) {
        let expected = parseHarmonyFrameRateValue(parts[0], "expected-frame-rate")
        let low = if (expected < 60) { expected } else { 60 }
        return HarmonyFrameRate(low, expected, expected)
    }
    if (parts.size != 3) {
        throw CuicError("expected-frame-rate must be 'N' or 'min,max,expected', got '${raw}'")
    }
    let minimum = parseHarmonyFrameRateValue(parts[0], "expected-frame-rate min")
    let maximum = parseHarmonyFrameRateValue(parts[1], "expected-frame-rate max")
    let expected = parseHarmonyFrameRateValue(parts[2], "expected-frame-rate expected")
    if (minimum > maximum || expected < minimum || expected > maximum) {
        throw CuicError("expected-frame-rate requires min <= expected <= max, got '${raw}'")
    }
    HarmonyFrameRate(minimum, maximum, expected)
}

func harmonyStageBridgeSource(frameRate: HarmonyFrameRate): String {
    "// Generated by `cuic stage harmony`.\n" +
    "//\n" +
    "// Bridges the ArkUI XComponent native window into the provider pack's\n" +
    "// process-local surface registry. The pack exports exactly four entry points;\n" +
    "// they are declared here because the published pack manifest projects the\n" +
    "// libraries but not `port/harmony/sdl3/canghui_ohos_properties.h`, which stays\n" +
    "// the source of truth for these signatures.\n" +
    "#include <cstdint>\n" +
    "#include <cstdio>\n" +
    "#include <napi/native_api.h>\n" +
    "#include <ace/xcomponent/native_interface_xcomponent.h>\n\n" +
    "extern \"C\" {\n" +
    "int32_t CangHUI_OHOS_SurfacePublish(void* native_window, int32_t width, int32_t height, float scale);\n" +
    "void CangHUI_OHOS_SurfaceClear(void* native_window);\n" +
    "int32_t CangHUI_OHOS_SurfaceAttached(void);\n" +
    "}\n\n" +
    "namespace {\n" +
    "// Geometry reaches the registry in vp; the pack applies `scale` when it maps\n" +
    "// the surface to pixels. The ArkTS host does not expose a density value to the\n" +
    "// NDK path, so the bridge publishes the neutral scale and records it in the\n" +
    "// surface state string for device replay.\n" +
    "constexpr float kSurfaceScale = 1.0f;\n\n" +
    "// Expected frame rate range. `cuic stage harmony` bakes the configured value;\n" +
    "// zero means \"not configured\" and leaves the platform default untouched.\n" +
    "int32_t gRateMin = ${frameRate.min};\n" +
    "int32_t gRateMax = ${frameRate.max};\n" +
    "int32_t gRateExpected = ${frameRate.expected};\n\n" +
    "OH_NativeXComponent* gComponent = nullptr;\n" +
    "void* gWindow = nullptr;\n" +
    "int32_t gWidth = 0;\n" +
    "int32_t gHeight = 0;\n" +
    "uint64_t gPublishes = 0;\n\n" +
    "// Asks RenderService for the configured refresh band. A 120 request on a\n" +
    "// 60 Hz active mode is what makes the panel switch modes, so this must run on\n" +
    "// every surface create/change rather than once at module load.\n" +
    "void ApplyExpectedFrameRate() {\n" +
    "    if (gComponent == nullptr || gRateExpected <= 0) { return; }\n" +
    "    OH_NativeXComponent_ExpectedRateRange range{gRateMin, gRateMax, gRateExpected};\n" +
    "    OH_NativeXComponent_SetExpectedFrameRateRange(gComponent, &range);\n}\n\n" +
    "void Publish() {\n" +
    "    if (gWindow == nullptr) { return; }\n" +
    "    uint64_t width = 0;\n" +
    "    uint64_t height = 0;\n" +
    "    if (gComponent != nullptr &&\n" +
    "        OH_NativeXComponent_GetXComponentSize(gComponent, gWindow, &width, &height) == 0) {\n" +
    "        if (width > 0) { gWidth = static_cast<int32_t>(width); }\n" +
    "        if (height > 0) { gHeight = static_cast<int32_t>(height); }\n" +
    "    }\n" +
    "    if (gWidth <= 0 || gHeight <= 0) { return; }\n" +
    "    if (CangHUI_OHOS_SurfacePublish(gWindow, gWidth, gHeight, kSurfaceScale) == 0) {\n" +
    "        gPublishes += 1;\n" +
    "    }\n}\n\n" +
    "void OnSurfaceCreated(OH_NativeXComponent* component, void* window) {\n" +
    "    gComponent = component;\n" +
    "    gWindow = window;\n" +
    "    ApplyExpectedFrameRate();\n" +
    "    Publish();\n}\n\n" +
    "void OnSurfaceChanged(OH_NativeXComponent* component, void* window) {\n" +
    "    gComponent = component;\n" +
    "    gWindow = window;\n" +
    "    ApplyExpectedFrameRate();\n" +
    "    Publish();\n}\n\n" +
    "void OnSurfaceDestroyed(OH_NativeXComponent* component, void* window) {\n" +
    "    (void)component;\n" +
    "    if (window != nullptr) { CangHUI_OHOS_SurfaceClear(window); }\n" +
    "    gComponent = nullptr;\n" +
    "    gWindow = nullptr;\n" +
    "    gWidth = 0;\n" +
    "    gHeight = 0;\n}\n\n" +
    "// Diagnostics for device replay: proves the surface really reached the pack.\n" +
    "napi_value SurfaceState(napi_env env, napi_callback_info info) {\n" +
    "    (void)info;\n" +
    "    char buffer[160] = {0};\n" +
    "    int written = snprintf(buffer, sizeof(buffer),\n" +
    "        \"attached=%d width=%d height=%d scale=%.1f publishes=%llu registry=%d\",\n" +
    "        gWindow != nullptr ? 1 : 0, gWidth, gHeight, kSurfaceScale,\n" +
    "        static_cast<unsigned long long>(gPublishes), CangHUI_OHOS_SurfaceAttached());\n" +
    "    if (written < 0) { return nullptr; }\n" +
    "    napi_value value = nullptr;\n" +
    "    napi_create_string_utf8(env, buffer, NAPI_AUTO_LENGTH, &value);\n" +
    "    return value;\n}\n\n" +
    "napi_value Init(napi_env env, napi_value exports) {\n" +
    "    napi_value xcomponent = nullptr;\n" +
    "    if (napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &xcomponent) == napi_ok &&\n" +
    "        xcomponent != nullptr) {\n" +
    "        OH_NativeXComponent* component = nullptr;\n" +
    "        if (napi_unwrap(env, xcomponent, reinterpret_cast<void**>(&component)) == napi_ok) {\n" +
    "            gComponent = component;\n" +
    "        }\n" +
    "    }\n" +
    "    static OH_NativeXComponent_Callback callback = {};\n" +
    "    callback.OnSurfaceCreated = OnSurfaceCreated;\n" +
    "    callback.OnSurfaceChanged = OnSurfaceChanged;\n" +
    "    callback.OnSurfaceDestroyed = OnSurfaceDestroyed;\n" +
    "    if (gComponent != nullptr) { OH_NativeXComponent_RegisterCallback(gComponent, &callback); }\n" +
    "    napi_property_descriptor descriptors[] = {\n" +
    "        {\"surfaceState\", nullptr, SurfaceState, nullptr, nullptr, nullptr, napi_default, nullptr}\n" +
    "    };\n" +
    "    napi_define_properties(env, exports,\n" +
    "        sizeof(descriptors) / sizeof(descriptors[0]), descriptors);\n" +
    "    return exports;\n}\n" +
    "}  // namespace\n\n" +
    "// Runtime override for the baked value. Kept out of the ArkTS page so a\n" +
    "// product can change the band without regenerating the projection.\n" +
    "extern \"C\" int32_t CangHUI_OHOS_SetExpectedFrameRateRange(int32_t minimum, int32_t maximum,\n" +
    "    int32_t expected) {\n" +
    "    if (expected <= 0 || minimum <= 0 || maximum < minimum ||\n" +
    "        expected < minimum || expected > maximum) {\n" +
    "        return -1;\n" +
    "    }\n" +
    "    gRateMin = minimum;\n" +
    "    gRateMax = maximum;\n" +
    "    gRateExpected = expected;\n" +
    "    ApplyExpectedFrameRate();\n" +
    "    return 0;\n}\n\n" +
    "static napi_module canghuiSurfaceBridgeModule = {\n" +
    "    .nm_version = 1,\n" +
    "    .nm_flags = 0,\n" +
    "    .nm_filename = nullptr,\n" +
    "    .nm_register_func = Init,\n" +
    "    .nm_modname = \"canghui_surface_bridge\",\n" +
    "    .nm_priv = nullptr,\n" +
    "    .reserved = {0}\n};\n\n" +
    "extern \"C\" __attribute__((constructor)) void RegisterCangHuiSurfaceBridge() {\n" +
    "    napi_module_register(&canghuiSurfaceBridgeModule);\n}\n"
}

func harmonyStagePngBytes(): Array<UInt8> {
    [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82,0,0,0,1,0,0,0,1,8,6,0,0,0,31,21,196,137,
     0,0,0,10,73,68,65,84,120,156,99,0,1,0,0,5,0,1,13,10,45,180,0,0,0,0,73,69,78,68,174,66,96,130]
}

func writeHarmonyStageBinary(path: String, bytes: Array<UInt8>): Unit {
    let parent = dirnameOf(path)
    if (!parent.isEmpty() && !exists(parent)) { Directory.create(parent, recursive: true) }
    File.writeTo(path, bytes)
}

func harmonyStageHvigor(root: String, devEco: String): (Int64, String, String) {
    let devEcoSdk = joinPath(devEco, "sdk")
    let hvigor = joinPath(devEco, "tools/hvigor/bin/hvigorw")
    let (code, out, err) = executeWithOutput("/usr/bin/env", [
        "DEVECO_SDK_HOME=${devEcoSdk}",
        hvigor, "assembleHap",
        "--mode", "module", "-p", "product=default", "-p", "buildMode=debug", "--no-daemon"],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe,
        workingDirectory: Some(Path(root)))
    (code, String.fromUtf8(out), String.fromUtf8(err))
}

func harmonyStageBuiltHap(root: String): String {
    let path = joinPath(root, "entry/build/default/outputs/default/entry-default-unsigned.hap")
    if (!exists(path)) { throw CuicError("hvigor reported success but produced no HAP: ${path}") }
    path
}

func harmonyStageReceipt(manifest: ApplicationManifest, project: String, staging: String,
    toolchain: String, provider: String, cangjieSources: String, sourceNames: Array<String>,
    library: String, artifact: String, projectionReceipt: String,
    closure: HarmonyStageClosure, compilerVersion: String, readback: Array<String>,
    appCheck: String, signMode: String, shipped: String, framework: String, devEco: String,
    abi: String): String {
    let sources = ArrayList<String>()
    for (name in sourceNames) { sources.add("\"${harmonyJsonEscape(name)}\"") }
    let joinedSources = String.join(sources.toArray(), delimiter: ", ")
    let frameworkCommit = harmonyStageGitCommit(framework)
    let providerCommit = harmonyStageGitCommit(provider)
    let providerDigest = harmonyStageProjectionProviderDigest(projectionReceipt)
    let hvigorVersion = harmonyStageToolVersion(joinPath(devEco, "tools/hvigor/bin/hvigorw"), ["--version"])
    let javaVersion = harmonyStageToolVersion(harmonyJavaCommand(), ["-version"])
    "{\n" +
    "  \"protocol\": \"${HARMONY_STAGE_PROTOCOL}\",\n" +
    "  \"targetPackage\": \"${harmonyJsonEscape(manifest.harmonyTargetPackage)}\",\n" +
    "  \"entryFunction\": \"${harmonyJsonEscape(manifest.harmonyEntryFunction)}\",\n" +
    "  \"project\": \"${harmonyJsonEscape(project)}\",\n" +
    "  \"projectionReceipt\": \"${harmonyJsonEscape(projectionReceipt)}\",\n" +
    "  \"projectionSources\": \"${harmonyJsonEscape(cangjieSources)}\",\n" +
    "  \"cangjieSources\": [${joinedSources}],\n" +
    "  \"toolchain\": \"${harmonyJsonEscape(toolchain)}\",\n" +
    "  \"frameworkCommit\": \"${harmonyJsonEscape(frameworkCommit)}\",\n" +
    "  \"providerCommit\": \"${harmonyJsonEscape(providerCommit)}\",\n" +
    "  \"providerDigest\": \"${harmonyJsonEscape(providerDigest)}\",\n" +
    "  \"targetAbi\": \"${harmonyJsonEscape(abi)}\",\n" +
    "  \"toolVersions\": {\"cangjie\": \"${harmonyJsonEscape(compilerVersion)}\", " +
    "\"hvigor\": \"${harmonyJsonEscape(hvigorVersion)}\", " +
    "\"java\": \"${harmonyJsonEscape(javaVersion)}\"},\n" +
    "  \"compilerVersion\": \"${harmonyJsonEscape(compilerVersion)}\",\n" +
    "  \"provider\": \"${harmonyJsonEscape(provider)}\",\n" +
    "  \"cangjieLibrary\": \"${harmonyJsonEscape(library)}\",\n" +
    "  \"cangjieLibraryBytes\": ${harmonyPackageFileSize(library)},\n" +
    "  \"cangjieLibrarySha256\": \"${harmonyPackageFileDigest(library)}\",\n" +
    "  \"hap\": \"${harmonyJsonEscape(artifact)}\",\n" +
    "  \"hapBytes\": ${harmonyPackageFileSize(artifact)},\n" +
    "  \"hapSha256\": \"${harmonyPackageFileDigest(artifact)}\",\n" +
    "  \"nativeClosure\": [${String.join(closure.decisions.toArray(), delimiter: ", ")}],\n" +
    "  \"nativeClosureBundled\": ${closure.bundled.size},\n" +
    "  \"nativeClosureDenied\": [${String.join(closure.denied.toArray(), delimiter: ", ")}],\n" +
    "  \"readback\": [${String.join(readback, delimiter: ", ")}],\n" +
    "  \"appCheck\": \"${harmonyJsonEscape(appCheck)}\",\n" +
    "  \"signMode\": \"${harmonyJsonEscape(signMode)}\",\n" +
    "  \"shippedArtifact\": \"${harmonyJsonEscape(shipped)}\",\n" +
    "  \"stages\": [\"prepare\", \"cangjie-cross-compile\", \"arkts-project\", \"assembleHap\", " +
    "\"readback\", \"app-check\"],\n" +
    "  \"stagingDirectory\": \"${harmonyJsonEscape(staging)}\",\n" +
    "  \"signing\": \"none (unsigned artifact)\"\n" +
    "}\n"
}

func harmonyPackageFileSize(path: String): Int64 {
    File.readFrom(path).size
}
