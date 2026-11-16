package chui.diagnostic

@When[debug]
private func guardKitPrefixLengthAt(runes: Array<Rune>, index: Int64, prefix: String): Int64 {
    let prefixRunes = prefix.toRuneArray()
    if (index + prefixRunes.size > runes.size) { return 0 }
    for (offset in 0..prefixRunes.size) {
        if (runes[index + offset] != prefixRunes[offset]) { return 0 }
    }
    prefixRunes.size
}

@When[debug]
private func guardKitIsPathStart(runes: Array<Rune>, index: Int64): Int64 {
    for (prefix in ["/Users/", "/home/", "/private/", "/var/folders/", "C:\\Users\\"]) {
        let length = guardKitPrefixLengthAt(runes, index, prefix)
        if (length > 0) { return length }
    }
    0
}

@When[debug]
private func guardKitIsTokenRune(rune: Rune): Bool {
    let value = UInt32(rune)
    (value >= 48 && value <= 57) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122) ||
        value == 43 || value == 47 || value == 61 || value == 95 || value == 45
}

@When[debug]
private func guardKitIsSeparator(rune: Rune): Bool {
    let value = UInt32(rune)
    value == 32 || value == 9 || value == 10 || value == 34 || value == 39
}

@When[debug]
private func guardKitSecretKeyEnd(runes: Array<Rune>, index: Int64): Int64 {
    for (key in ["token=", "secret=", "password=", "authorization:"]) {
        let length = guardKitPrefixLengthAt(runes, index, key)
        if (length > 0) { return length }
    }
    0
}

/**
 * Redacts private paths, credential-shaped values and long opaque tokens, then
 * cuts the result to `maxLength` runes. GuardKit never stores raw input.
 */
@When[debug]
internal func guardKitRedact(text: String, maxLength: Int64): String {
    if (text.isEmpty()) { return "" }
    let runes = text.toRuneArray()
    let lower = text.toAsciiLower().toRuneArray()
    var out = ""
    var produced: Int64 = 0
    var index: Int64 = 0
    while (index < runes.size && produced < maxLength) {
        let pathPrefix = guardKitIsPathStart(runes, index)
        if (pathPrefix > 0) {
            out += "<path>"
            produced += 6
            var next = index + pathPrefix
            while (next < runes.size && !guardKitIsSeparator(runes[next])) { next += 1 }
            index = next
            continue
        }
        let secretKey = guardKitSecretKeyEnd(lower, index)
        if (secretKey > 0) {
            out += "<redacted>"
            produced += 10
            var next = index + secretKey
            while (next < runes.size && !guardKitIsSeparator(runes[next])) { next += 1 }
            index = next
            continue
        }
        var tokenEnd = index
        while (tokenEnd < runes.size && guardKitIsTokenRune(runes[tokenEnd])) { tokenEnd += 1 }
        if (tokenEnd - index >= 32) {
            out += "<token>"
            produced += 7
            index = tokenEnd
            continue
        }
        out += runes[index].toString()
        produced += 1
        index += 1
    }
    if (index < runes.size) { out += "…" }
    out
}

/** Keeps only identifier-safe bytes for event names and correlation ids. */
@When[debug]
internal func guardKitSafeLabel(value: String, maxLength: Int64): String {
    var out = ""
    var produced: Int64 = 0
    for (rune in value.toRuneArray()) {
        if (produced >= maxLength) { break }
        let code = UInt32(rune)
        let allowed = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
            (code >= 97 && code <= 122) || code == 46 || code == 95 || code == 45 || code == 58
        if (!allowed) { continue }
        out += rune.toString()
        produced += 1
    }
    out
}

@When[debug]
internal func guardKitEscape(value: String): String {
    var out = ""
    for (rune in value.toRuneArray()) {
        let code = UInt32(rune)
        if (code == 34) {
            out += "\\\""
        } else if (code == 92) {
            out += "\\\\"
        } else if (code < 32) {
            out += " "
        } else {
            out += rune.toString()
        }
    }
    out
}
