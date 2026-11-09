package cuic

import std.fs.{Directory, File, exists, removeIfExists}

@Test
func harmonyPackageOptionsRejectInvalidValues(): Unit {
    var rejected = 0
    try {
        parseHarmonyPackageOptions(["--sign", "release"], 0)
    } catch (_: CuicError) {
        rejected += 1
    }
    try {
        parseHarmonyPackageOptions(["--sign", "material"], 0)
    } catch (_: CuicError) {
        rejected += 1
    }
    try {
        parseHarmonyPackageOptions(["--bundle"], 0)
    } catch (_: CuicError) {
        rejected += 1
    }
    try {
        parseHarmonyPackageOptions(["--unknown"], 0)
    } catch (_: CuicError) {
        rejected += 1
    }
    if (rejected != 4) {
        throw Exception("expected four rejected option sets, got ${rejected}")
    }
}

@Test
func harmonyPackageOptionsAcceptDefaultsAndFlags(): Unit {
    let options = parseHarmonyPackageOptions(
        ["--build", "/tmp/build", "--bundle", "dev.example.app", "--out", "dist",
         "--sign", "debug", "--device", "192.168.0.110:5555", "--json"], 0)
    if (options.buildDirectory != "/tmp/build") { throw Exception("build directory not parsed") }
    if (options.bundleName != "dev.example.app") { throw Exception("bundle not parsed") }
    if (options.outputDirectory != "dist") { throw Exception("output not parsed") }
    if (options.signMode != "debug") { throw Exception("sign mode not parsed") }
    if (options.deviceId != "192.168.0.110:5555") { throw Exception("device not parsed") }
    if (!options.json) { throw Exception("json flag not parsed") }
}

@Test
func harmonyPackageBundleNameAndEscapingWork(): Unit {
    let directory = joinPath(currentDirectory(), "target/harmony-package-fixture")
    _ = removeIfExists(directory, recursive: true)
    Directory.create(directory, recursive: true)
    let moduleJson = joinPath(directory, "module.json")
    let json = "{\"app\":{\"bundleName\":\"dev.example.demo\",\"versionName\":\"1.0.0\"},\"module\":{\"name\":\"entry\",\"type\":\"entry\"}}"
    File.writeTo(moduleJson, json.toArray())
    let bundle = harmonyPackageBundleName(moduleJson)
    if (bundle != "dev.example.demo") {
        throw Exception("bundle name extraction failed: ${bundle}")
    }
    let escaped = harmonyJsonEscape("a\"b\\c")
    if (escaped != "a\\\"b\\\\c") {
        throw Exception("json escaping failed: ${escaped}")
    }
}

@Test
func harmonyPackageShortNameIsPathSafe(): Unit {
    if (harmonyPackageShortName("dev.example.demo") != "dev-example-demo") {
        throw Exception("short name is not path safe")
    }
    if (harmonyPackageShortName("") != "canghui-app") {
        throw Exception("empty bundle must fall back to a default short name")
    }
}

@Test
func harmonyPackageRejectsMissingBuildDirectory(): Unit {
    var rejected = false
    try {
        validateHarmonyPackageBuild(currentDirectory(), "/tmp/definitely-missing-canghui-build")
    } catch (_: CuicError) {
        rejected = true
    }
    if (!rejected) {
        throw Exception("missing build directory was accepted")
    }
}
