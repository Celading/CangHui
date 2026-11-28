package cuic

import std.collection.{ArrayList, HashMap}
import std.convert.*
import std.fs.{File, FileInfo}

func readSourceSdkText(path: String, limit: Int64): String {
    let info = FileInfo(path)
    if (!info.isRegular() || info.isSymbolicLink() || info.size > limit) {
        throw CuicError("source SDK metadata must be a bounded regular file: " + path)
    }
    let bytes = File.readFrom(path)
    if (bytes.size > limit) { throw CuicError("source SDK metadata exceeds size limit") }
    String.fromUtf8(bytes)
}

/**
 * Whether the compiler behind `output` can build this source SDK.
 *
 * The SDK records the compiler it was assembled with, and that was compared
 * for exact equality. A newer compiler is a supported host for an older SDK —
 * refusing it forced every SDK bump to be re-cut even when nothing in the
 * framework needed the older toolchain. The floor still has to hold, so a
 * version below the recorded one is rejected.
 */
func sourceSdkCompilerMatches(output: String, target!: String = "macos-arm64"): Bool {
    let lines = trimAscii(output).split("\n")
    let triple = sourceSdkTargetTriple(target)
    if (triple.isEmpty() || lines.size != 2 || trimAscii(lines[1]) != "Target: " + triple) {
        return false
    }
    let prefix = "Cangjie Compiler: "
    let first = trimAscii(lines[0])
    if (!startsWithText(first, prefix)) { return false }
    let rest = substringFrom(first, prefix.size)
    let separator = indexOfText(rest, " ")
    if (separator < 0) { return false }
    let version = substringTo(rest, separator)
    let flavor = substringFrom(rest, separator + 1)
    if (flavor != "(cjnative)") { return false }
    return sourceSdkCompilerAtLeast(version, SOURCE_SDK_COMPILER_FLOOR)
}

/**
 * Compares dotted numeric versions, ignoring a trailing pre-release suffix.
 *
 * `sourceSdkVersionParts` refuses suffixes on purpose (metadata fields must be
 * plain), but a compiler banner can read `1.2.0-beta.1`, which is still a
 * valid host for the floor. Numeric core only; anything unparseable fails
 * closed.
 */
func sourceSdkCompilerAtLeast(actual: String, floor: String): Bool {
    let actualCore = compilerNumericCore(actual)
    let floorCore = compilerNumericCore(floor)
    if (actualCore.isEmpty() || floorCore.isEmpty()) { return false }
    let a = try { sourceSdkVersionParts(actualCore, 1) } catch (_: Exception) { return false }
    let b = try { sourceSdkVersionParts(floorCore, 1) } catch (_: Exception) { return false }
    for (i in 0..max(a.size, b.size)) {
        let av = if (i < a.size) { a[i] } else { 0 }
        let bv = if (i < b.size) { b[i] } else { 0 }
        if (av > bv) { return true }
        if (av < bv) { return false }
    }
    true
}

/** Leading `d.d.d` of a version string, stopping at any non-numeric tail. */
private func compilerNumericCore(value: String): String {
    var end: Int64 = 0
    let runes = value.toRuneArray()
    for (r in runes) {
        if ((r >= r'0' && r <= r'9') || r == r'.') {
            end += 1
        } else {
            break
        }
    }
    if (end == 0) { return "" }
    var core = String(runes[0..end])
    while (core.endsWith(".")) {
        core = substringTo(core, core.size - 1)
    }
    core
}

func sourceSdkVersionParts(value: String, minimumParts: Int64): Array<Int64> {
    let parts = value.split(".")
    if (parts.size < minimumParts || parts.size > 3) { throw CuicError("invalid SDK version: " + value) }
    let result = ArrayList<Int64>()
    for (part in parts) {
        if (part.isEmpty() || part.size > 9) { throw CuicError("invalid SDK version: " + value) }
        for (r in part.toRuneArray()) {
            if (r < r'0' || r > r'9') { throw CuicError("invalid SDK version: " + value) }
        }
        result.add(Int64.parse(part))
    }
    result.toArray()
}

func sourceSdkPackageIdentityMatches(text: String, name: String, version: String): Bool {
    if (text.size > 65536) { return false }
    var inPackage = false
    var packageSeen = false
    var foundName = ""
    var foundVersion = ""
    for (raw in text.split("\n")) {
        let line = trimAscii(raw)
        if (line.isEmpty() || startsWithText(line, "#")) { continue }
        if (startsWithText(line, "[")) {
            inPackage = line == "[package]"
            if (inPackage && packageSeen) { return false }
            if (inPackage) { packageSeen = true }
            continue
        }
        if (!inPackage) { continue }
        let separator = indexOfText(line, "=")
        if (separator < 0) { continue }
        let key = trimAscii(substringTo(line, separator))
        if (key != "name" && key != "version") { continue }
        // Exported CJPM package names/versions are simple quoted strings, not expressions.
        let value = trimAscii(substringFrom(line, separator + 1))
        if (key == "name") {
            if (!foundName.isEmpty()) { return false }
            foundName = value
        } else {
            if (!foundVersion.isEmpty()) { return false }
            foundVersion = value
        }
    }
    foundName == "\"" + name + "\"" && foundVersion == "\"" + version + "\""
}

func verifySourceSdkPackageIdentity(root: String, fields: HashMap<String, String>): Unit {
    let framework = joinPath(root, "framework/cjpm.toml")
    let kit = joinPath(root, "framework/packages/kit/cjpm.toml")
    requireFile(framework, "source SDK framework package is missing")
    requireFile(kit, "source SDK Kit package is missing")
    if (!sourceSdkPackageIdentityMatches(readSourceSdkText(framework, 65536), "chui", fields["frameworkVersion"]) ||
        !sourceSdkPackageIdentityMatches(readSourceSdkText(kit, 65536), "canghui_kit", fields["kitVersion"])) {
        throw CuicError("source SDK package name/version differs from its manifest")
    }
}
