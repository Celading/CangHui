package cuic

import std.collection.{ArrayList, HashMap}
import std.env.getVariable
import std.fs.{Directory, File, exists, removeIfExists}
import std.process.{ProcessRedirect, executeWithOutput}

let HARMONY_PACKAGE_PROTOCOL = "canghui.harmony-package/v1"
let HARMONY_PACKAGE_DEFAULT_SDK =
    "/Applications/DevTools/DevEco-Studio.app/Contents/sdk/default/openharmony"

/**
 * Options for `cuic package harmony`.
 *
 * The command packages one already-staged HarmonyOS module directory. Staging
 * (compiling Cangjie for aarch64-linux-ohos and generating the ArkTS shell) is a
 * separate concern; this command owns the package, sign, verify and install
 * stages and records exactly which stage passed.
 */
struct HarmonyPackageOptions {
    var project: String = ""
    var buildDirectory: String = ""
    var bundleName: String = ""
    var outputDirectory: String = ""
    var signMode: String = "none"
    var materialFile: String = ""
    var deviceId: String = ""
    var json: Bool = false
}

struct HarmonyPackageToolset {
    let java: String
    let packingJar: String
    let signJar: String
    let sdkRoot: String

    init(java: String, packingJar: String, signJar: String, sdkRoot: String) {
        this.java = java
        this.packingJar = packingJar
        this.signJar = signJar
        this.sdkRoot = sdkRoot
    }
}

func harmonyPackageCommand(args: Array<String>, start: Int64, framework: String): Int64 {
    let options = parseHarmonyPackageOptions(args, start)
    let project = if (options.project.size == 0) { resolveProject("", "") }
        else { resolveProject(options.project, "") }
    let buildDirectory = if (options.buildDirectory.size == 0) {
        joinPath(project, ".canghui/generated/harmony/build")
    } else { absoluteHarmonyPath(project, options.buildDirectory) }
    validateHarmonyPackageBuild(project, buildDirectory)
    let bundleName = if (options.bundleName.size == 0) {
        harmonyPackageBundleName(joinPath(buildDirectory, "module.json"))
    } else { options.bundleName }
    let tools = harmonyPackageToolset()
    let outputDirectory = if (options.outputDirectory.size == 0) {
        joinPath(project, "dist/harmony")
    } else { absoluteHarmonyPath(project, options.outputDirectory) }
    if (!exists(outputDirectory)) { Directory.create(outputDirectory, recursive: true) }

    let shortName = harmonyPackageShortName(bundleName)
    let unsigned = joinPath(outputDirectory, "${shortName}-all-unsigned.hap")
    runHarmonyPackingTool(tools, buildDirectory, unsigned)

    var signed = ""
    var verifyVerdict = "not-requested"
    if (options.signMode != "none") {
        signed = joinPath(outputDirectory, "${shortName}-all-signed.hap")
        if (options.signMode == "debug") {
            signHarmonyPackageWithSdkDebugMaterial(tools, unsigned, signed, bundleName, options.deviceId)
        } else if (options.signMode == "material") {
            signHarmonyPackageWithMaterial(tools, unsigned, signed, options.materialFile)
        } else {
            throw CuicError("unknown --sign mode '${options.signMode}' (none|debug|material)")
        }
        verifyVerdict = verifyHarmonyPackageWithSignTool(tools, signed, outputDirectory)
    }

    var installVerdict = "not-requested"
    if (options.deviceId.size > 0) {
        let artifact = if (signed.size > 0) { signed } else { unsigned }
        installVerdict = installHarmonyPackage(options.deviceId, artifact)
    }

    let receipt = harmonyPackageReceipt(options, project, buildDirectory, bundleName,
        outputDirectory, unsigned, signed, verifyVerdict, installVerdict, tools)
    File.writeTo(joinPath(outputDirectory, "package-receipt.json"), receipt.toArray())
    if (options.json) { println(receipt) }
    else {
        println("Harmony package ready (${HARMONY_PACKAGE_PROTOCOL})")
        println("bundle: ${bundleName}")
        println("unsigned: ${unsigned}")
        if (signed.size > 0) { println("signed: ${signed}") }
        println("verify: ${verifyVerdict}")
        if (installVerdict != "not-requested") { println("install: ${installVerdict}") }
        println("receipt: ${joinPath(outputDirectory, "package-receipt.json")}")
    }
    0
}

func parseHarmonyPackageOptions(args: Array<String>, start: Int64): HarmonyPackageOptions {
    var options = HarmonyPackageOptions()
    var i = start
    while (i < args.size) {
        let current = args[i]
        if (current == "--json") { options.json = true; i += 1; continue }
        if (current == "--build" || current == "--bundle" || current == "--out" ||
            current == "--sign" || current == "--material" || current == "--device") {
            if (i + 1 >= args.size) { throw CuicError("${current} requires a value") }
            let value = args[i + 1]
            if (current == "--build") { options.buildDirectory = value }
            else if (current == "--bundle") { options.bundleName = value }
            else if (current == "--out") { options.outputDirectory = value }
            else if (current == "--sign") { options.signMode = value }
            else if (current == "--material") { options.materialFile = value }
            else { options.deviceId = value }
            i += 2
            continue
        }
        if (startsWithText(current, "-")) {
            throw CuicError("unknown package harmony option '${current}'")
        }
        if (options.project.size > 0) { throw CuicError("package harmony accepts one project") }
        options.project = current
        i += 1
    }
    if (options.signMode != "none" && options.signMode != "debug" && options.signMode != "material") {
        throw CuicError("--sign accepts none, debug or material")
    }
    if (options.signMode == "material" && options.materialFile.size == 0) {
        throw CuicError("--sign material requires --material <file>")
    }
    options
}

func absoluteHarmonyPath(project: String, path: String): String {
    if (startsWithText(path, "/")) { path } else { joinPath(project, path) }
}

func validateHarmonyPackageBuild(project: String, buildDirectory: String): Unit {
    if (!exists(buildDirectory)) {
        throw CuicError("Harmony package build directory is missing: ${buildDirectory}")
    }
    let moduleJson = joinPath(buildDirectory, "module.json")
    if (!exists(moduleJson)) {
        throw CuicError("Harmony package build directory has no module.json: ${buildDirectory}")
    }
}

func harmonyPackageSdkRoot(): String {
    match (getVariable("CANGHUI_OHOS_SDK")) {
        case Some(value) =>
            let trimmed = trimAscii(value)
            if (trimmed.size > 0) { return trimmed }
        case None => ()
    }
    HARMONY_PACKAGE_DEFAULT_SDK
}

func harmonyPackageToolset(): HarmonyPackageToolset {
    let sdk = harmonyPackageSdkRoot()
    let packingJar = joinPath(sdk, "toolchains/lib/app_packing_tool.jar")
    let signJar = joinPath(sdk, "toolchains/lib/hap-sign-tool.jar")
    if (!exists(packingJar)) {
        throw CuicError("app_packing_tool.jar is missing under ${sdk}; set CANGHUI_OHOS_SDK")
    }
    if (!exists(signJar)) {
        throw CuicError("hap-sign-tool.jar is missing under ${sdk}; set CANGHUI_OHOS_SDK")
    }
    HarmonyPackageToolset(harmonyJavaCommand(), packingJar, signJar, sdk)
}

func harmonyJavaCommand(): String {
    match (getVariable("JAVA_HOME")) {
        case Some(value) =>
            let candidate = joinPath(trimAscii(value), "bin/java")
            if (exists(candidate)) { return candidate }
        case None => ()
    }
    "java"
}

func runHarmonyTool(tool: HarmonyPackageToolset, jar: String, arguments: Array<String>,
    label: String): String {
    let all = ArrayList<String>()
    all.add("-jar")
    all.add(jar)
    for (argument in arguments) { all.add(argument) }
    let (code, stdout, stderr) = executeWithOutput(tool.java, all.toArray(),
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    if (code != 0) {
        let detail = trimAscii(String.fromUtf8(stdout) + "\n" + String.fromUtf8(stderr))
        throw CuicError("${label} failed (exit ${code}): ${detail}")
    }
    trimAscii(String.fromUtf8(stdout))
}

func runHarmonyPackingTool(tool: HarmonyPackageToolset, buildDirectory: String,
    output: String): Unit {
    let arguments = ArrayList<String>()
    arguments.add("--mode")
    arguments.add("hap")
    arguments.add("--json-path")
    arguments.add(joinPath(buildDirectory, "module.json"))
    for ((flag, name) in [("--ets-path", "ets"), ("--resources-path", "resources"),
        ("--index-path", "resources.index"), ("--lib-path", "libs"),
        ("--pack-info-path", "pack.info")]) {
        let candidate = joinPath(buildDirectory, name)
        if (exists(candidate)) {
            arguments.add(flag)
            arguments.add(candidate)
        }
    }
    arguments.add("--out-path")
    arguments.add(output)
    arguments.add("--force")
    arguments.add("true")
    if (exists(output)) { removeHarmonyFile(output) }
    _ = runHarmonyTool(tool, tool.packingJar, arguments.toArray(), "app_packing_tool")
}

func removeHarmonyFile(path: String): Unit {
    try {
        removeIfExists(path)
    } catch (_: Exception) {
        throw CuicError("cannot replace existing package artifact: ${path}")
    }
}

func harmonyPackageBundleName(moduleJsonPath: String): String {
    let text = String.fromUtf8(File.readFrom(moduleJsonPath))
    match (harmonyJsonStringField(text, "bundleName")) {
        case Some(value) => value
        case None => throw CuicError("module.json has no app.bundleName")
    }
}

func harmonyJsonStringField(text: String, field: String): Option<String> {
    let needle = "\"" + field + "\""
    match (text.indexOf(needle)) {
        case Some(index) =>
            let bytes = text.toArray()
            var cursor = index + needle.toArray().size
            while (cursor < bytes.size && bytes[cursor] != UInt8(58)) { cursor += 1 }
            if (cursor >= bytes.size) { return None }
            var quoteStart = cursor + 1
            while (quoteStart < bytes.size && bytes[quoteStart] != UInt8(34)) { quoteStart += 1 }
            if (quoteStart >= bytes.size) { return None }
            var quoteEnd = quoteStart + 1
            while (quoteEnd < bytes.size && bytes[quoteEnd] != UInt8(34)) { quoteEnd += 1 }
            if (quoteEnd >= bytes.size) { return None }
            var value = ""
            var k = quoteStart + 1
            while (k < quoteEnd) {
                value += String.fromUtf8([bytes[k]])
                k += 1
            }
            return Some(value)
        case None => return None
    }
}

func harmonyPackageShortName(bundleName: String): String {
    let trimmed = bundleName.replace(".", "-")
    if (trimmed.size == 0) { "canghui-app" } else { trimmed }
}

func signHarmonyPackageWithSdkDebugMaterial(tool: HarmonyPackageToolset, unsigned: String,
    signed: String, bundleName: String, deviceId: String): Unit {
    let work = joinPath(dirnameOf(signed), ".signing")
    if (!exists(work)) { Directory.create(work, recursive: true) }
    let templatePath = joinPath(tool.sdkRoot, "toolchains/lib/UnsgnedDebugProfileTemplate.json")
    if (!exists(templatePath)) {
        throw CuicError("SDK debug profile template is missing: ${templatePath}")
    }
    var profile = String.fromUtf8(File.readFrom(templatePath))
    profile = profile.replace("com.OpenHarmony.app.test", bundleName)
    if (deviceId.size > 0) {
        profile = replaceHarmonyDeviceIds(profile, deviceId)
    }
    let profileJson = joinPath(work, "profile.json")
    File.writeTo(profileJson, profile.toArray())

    let keystore = joinPath(tool.sdkRoot, "toolchains/lib/OpenHarmony.p12")
    let profileCert = joinPath(tool.sdkRoot, "toolchains/lib/OpenHarmonyProfileDebug.pem")
    let profileP7b = joinPath(work, "profile.p7b")
    let profileArgs = ArrayList<String>()
    for (value in ["sign-profile", "-keyAlias", "openharmony application profile debug",
        "-signAlg", "SHA256withECDSA", "-mode", "localSign", "-profileCertFile", profileCert,
        "-inFile", profileJson, "-keystoreFile", keystore, "-outFile", profileP7b,
        "-keyPwd", "123456", "-keystorePwd", "123456"]) { profileArgs.add(value) }
    _ = runHarmonyTool(tool, tool.signJar, profileArgs.toArray(), "hap-sign-tool sign-profile")

    let chain = harmonyDebugCertificateChain(tool, work, profile)
    let signArgs = ArrayList<String>()
    for (value in ["sign-app", "-keyAlias", "openharmony application release",
        "-signAlg", "SHA256withECDSA", "-mode", "localSign", "-appCertFile", chain,
        "-profileFile", profileP7b, "-inFile", unsigned, "-keystoreFile", keystore,
        "-outFile", signed, "-keyPwd", "123456", "-keystorePwd", "123456"]) { signArgs.add(value) }
    _ = runHarmonyTool(tool, tool.signJar, signArgs.toArray(), "hap-sign-tool sign-app")
}

func signHarmonyPackageWithMaterial(tool: HarmonyPackageToolset, unsigned: String,
    signed: String, materialFile: String): Unit {
    if (materialFile.size == 0 || !exists(materialFile)) {
        throw CuicError("signing material file is missing: ${materialFile}")
    }
    let text = String.fromUtf8(File.readFrom(materialFile))
    let material = HashMap<String, String>()
    for (field in ["keystoreFile", "keyAlias", "keyPwd", "keystorePwd", "appCertFile",
        "profileFile", "signAlg"]) {
        match (harmonyJsonStringField(text, field)) {
            case Some(value) => material[field] = value
            case None => ()
        }
    }
    for (required in ["keystoreFile", "keyAlias", "appCertFile", "profileFile"]) {
        if (!material.contains(required)) {
            throw CuicError("signing material file is missing ${required}")
        }
    }
    let signAlg = if (material.contains("signAlg")) { material["signAlg"] } else { "SHA256withECDSA" }
    let signArgs = ArrayList<String>()
    for (value in ["sign-app", "-keyAlias", material["keyAlias"], "-signAlg", signAlg,
        "-mode", "localSign", "-appCertFile", material["appCertFile"], "-profileFile",
        material["profileFile"], "-inFile", unsigned, "-keystoreFile", material["keystoreFile"],
        "-outFile", signed]) { signArgs.add(value) }
    if (material.contains("keyPwd")) {
        signArgs.add("-keyPwd")
        signArgs.add(material["keyPwd"])
    }
    if (material.contains("keystorePwd")) {
        signArgs.add("-keystorePwd")
        signArgs.add(material["keystorePwd"])
    }
    _ = runHarmonyTool(tool, tool.signJar, signArgs.toArray(), "hap-sign-tool sign-app")
}

func harmonyDebugCertificateChain(tool: HarmonyPackageToolset, work: String,
    templateText: String): String {
    let leaf = joinPath(work, "release.pem")
    match (harmonyDevelopmentCertificate(templateText)) {
        case Some(pem) => File.writeTo(leaf, pem.toArray())
        case None => throw CuicError("SDK debug profile template has no development-certificate")
    }
    let keystore = joinPath(tool.sdkRoot, "toolchains/lib/OpenHarmony.p12")
    let pieces = ArrayList<String>()
    pieces.add(String.fromUtf8(File.readFrom(leaf)))
    for ((alias, file) in [("openharmony application ca", "ca.pem"),
        ("openharmony application root ca", "rootca.pem")]) {
        let output = joinPath(work, file)
        let arguments = ArrayList<String>()
        for (value in ["-exportcert", "-rfc", "-alias", alias, "-keystore", keystore,
            "-storepass", "123456", "-storetype", "PKCS12", "-file", output]) { arguments.add(value) }
        let (code, _, stderr) = executeWithOutput("keytool", arguments.toArray())
        if (code != 0) {
            throw CuicError("keytool export failed for ${alias}: ${String.fromUtf8(stderr)}")
        }
        pieces.add(String.fromUtf8(File.readFrom(output)))
    }
    let chain = joinPath(work, "app-cert-chain.pem")
    var merged = ""
    for (piece in pieces) { merged += piece }
    File.writeTo(chain, merged.toArray())
    chain
}

func harmonyDevelopmentCertificate(templateText: String): Option<String> {
    let beginMarker = "-----BEGIN CERTIFICATE-----"
    let endMarker = "-----END CERTIFICATE-----"
    let begin = match (templateText.indexOf(beginMarker)) {
        case Some(value) => value
        case None => return None
    }
    let rest = substringFrom(templateText, begin)
    let end = match (rest.indexOf(endMarker)) {
        case Some(value) => value
        case None => return None
    }
    let raw = substringTo(rest, end + endMarker.toArray().size)
    Some(raw.replace("\\n", "\n") + "\n")
}

func replaceHarmonyDeviceIds(profile: String, deviceId: String): String {
    let marker = "\"device-ids\""
    let start = profile.indexOf(marker)
    match (start) {
        case Some(index) =>
            let open = profile.indexOf("[", index)
            let close = profile.indexOf("]", index)
            match (open) {
                case Some(openIndex) =>
                    match (close) {
                        case Some(closeIndex) =>
                            let head = substringFrom(profile, Int64(openIndex + 1))
                            let remainder = substringFrom(profile, Int64(closeIndex))
                            let replacement = "\"" + deviceId + "\""
                            return substringTo(profile, Int64(openIndex + 1)) + replacement + remainder
                        case None => profile
                    }
                case None => profile
            }
        case None => profile
    }
}

func verifyHarmonyPackageWithSignTool(tool: HarmonyPackageToolset, signed: String,
    work: String): String {
    let chain = joinPath(work, "verified-chain.cer")
    let profile = joinPath(work, "verified-profile.p7b")
    let arguments = ArrayList<String>()
    for (value in ["verify-app", "-inFile", signed, "-outCertChain", chain,
        "-outProfile", profile]) { arguments.add(value) }
    _ = runHarmonyTool(tool, tool.signJar, arguments.toArray(), "hap-sign-tool verify-app")
    "verify-app-success"
}

func installHarmonyPackage(deviceId: String, artifact: String): String {
    let (code, stdout, stderr) = executeWithOutput("hdc", ["-t", deviceId, "install", artifact],
        stdIn: ProcessRedirect.Inherit, stdOut: ProcessRedirect.Pipe, stdErr: ProcessRedirect.Pipe)
    let summary = trimAscii(String.fromUtf8(stdout) + " " + String.fromUtf8(stderr))
    if (code != 0) { return "install-failed (exit ${code}): ${summary}" }
    "install-success: ${summary}"
}

func dirnameOf(path: String): String {
    let normalized = trimTrailingSlash(path)
    let index = normalized.lastIndexOf("/")
    match (index) {
        case Some(value) => if (value <= 0) { "/" } else { substringTo(normalized, value) }
        case None => "."
    }
}

func harmonyPackageFileDigest(path: String): String {
    let (code, stdout, _) = executeWithOutput("/usr/bin/shasum", ["-a", "256", path])
    if (code != 0) { return "unavailable" }
    let text = trimAscii(String.fromUtf8(stdout))
    let space = text.indexOf(" ")
    match (space) {
        case Some(index) => substringTo(text, index)
        case None => text
    }
}

func harmonyPackageReceipt(options: HarmonyPackageOptions, project: String, buildDirectory: String,
    bundleName: String, output: String, unsigned: String, signed: String, verifyVerdict: String,
    installVerdict: String, tool: HarmonyPackageToolset): String {
    let lines = ArrayList<String>()
    lines.add("{")
    lines.add("  \"protocol\": \"${HARMONY_PACKAGE_PROTOCOL}\",")
    lines.add("  \"project\": \"${harmonyJsonEscape(project)}\",")
    lines.add("  \"buildDirectory\": \"${harmonyJsonEscape(buildDirectory)}\",")
    lines.add("  \"bundleName\": \"${harmonyJsonEscape(bundleName)}\",")
    lines.add("  \"outputDirectory\": \"${harmonyJsonEscape(output)}\",")
    lines.add("  \"unsignedHap\": ${harmonyPackageArtifactJson(unsigned)},")
    lines.add("  \"signedHap\": ${harmonyPackageArtifactJsonOrNull(signed)},")
    lines.add("  \"signMode\": \"${harmonyJsonEscape(options.signMode)}\",")
    lines.add("  \"verify\": \"${harmonyJsonEscape(verifyVerdict)}\",")
    lines.add("  \"install\": \"${harmonyJsonEscape(installVerdict)}\",")
    lines.add("  \"sdkRoot\": \"${harmonyJsonEscape(tool.sdkRoot)}\",")
    lines.add("  \"packingJar\": \"${harmonyJsonEscape(tool.packingJar)}\",")
    lines.add("  \"signToolJar\": \"${harmonyJsonEscape(tool.signJar)}\",")
    let signVerdict = if (signed.size > 0) { "signed" } else { "not-requested" }
    lines.add("  \"stages\": [\"package\", \"sign\", \"verify\", \"install\"],")
    lines.add("  \"stageVerdicts\": {\"package\": \"hap-written\", \"sign\": \"" +
        signVerdict + "\", \"verify\": \"" + harmonyJsonEscape(verifyVerdict) +
        "\", \"install\": \"" + harmonyJsonEscape(installVerdict) + "\"}")
    lines.add("}")
    var text = ""
    for (line in lines) { text += line + "\n" }
    text
}

func harmonyPackageArtifactJson(path: String): String {
    if (path.size == 0) { "null" } else {
        "{\"path\": \"${harmonyJsonEscape(path)}\", \"sha256\": \"${harmonyPackageFileDigest(path)}\"}"
    }
}

func harmonyPackageArtifactJsonOrNull(path: String): String {
    harmonyPackageArtifactJson(path)
}

func harmonyJsonEscape(value: String): String {
    var escaped = ""
    for (character in value.toArray()) {
        if (character == UInt8(34)) { escaped += "\\\"" }
        else if (character == UInt8(92)) { escaped += "\\\\" }
        else if (character == UInt8(10)) { escaped += "\\n" }
        else if (character == UInt8(13)) { escaped += "\\r" }
        else if (character == UInt8(9)) { escaped += "\\t" }
        else { escaped += String.fromUtf8([character]) }
    }
    escaped
}
