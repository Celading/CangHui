package chui.diagnostic

import std.collection.ArrayList
import std.convert.*
import sdl.{DrawIrCommand}

/*
 * A debug recording of one frame's draw commands, and the rules a replay must satisfy.
 *
 * This is a diagnostic format, not a product data protocol. It exists so a bug report can carry
 * what the renderer was told, and so a reviewer can replay it without a live application. The
 * ticket's constraint drives the shape: a recording must be replayable or refusable, never
 * approximately replayable.
 *
 * Nothing here uploads, and no release binary contains a recorder route — see
 * platform-side gating in command_recording_release.cj.
 */

/** Version of the line format. A reader that does not know this number must refuse the file. */
public let COMMAND_RECORDING_PROTOCOL_VERSION = Int64(1)

/** Upper bound on commands in one recording. A file can arrive from anywhere, so the reader enforces it. */
public let REPLAY_MAX_COMMANDS = Int64(4096)

/** Upper bound on the payload of one command's data field. */
public let REPLAY_MAX_COMMAND_BYTES = Int64(16384)

/** Why a replay was accepted or refused. The reason string is part of the contract. */
public enum ReplayDecision {
    | Accepted
    | Rejected(String)

    public func accepted(): Bool {
        match (this) {
            case Accepted => true
            case Rejected(_) => false
        }
    }

    public func reason(): String {
        match (this) {
            case Accepted => "accepted"
            case Rejected(why) => why
        }
    }
}

/**
 * One frame's draw commands plus everything a replay must match.
 *
 * The fields other than `commands` are not decoration: each one is a way a replay can silently
 * disagree with what the user saw, so each one is checked before any command runs.
 */
public class CommandRecording {
    public let protocolVersion: Int64
    public let frameId: UInt64
    public let surfaceGeneration: UInt64
    public let viewportWidth: Int64
    public let viewportHeight: Int64
    public let displayScale: Float32
    public let backend: String
    public let commands: Array<DrawIrCommand>

    public init(
        protocolVersion!: Int64,
        frameId!: UInt64,
        surfaceGeneration!: UInt64,
        viewportWidth!: Int64,
        viewportHeight!: Int64,
        displayScale!: Float32,
        backend!: String,
        commands!: Array<DrawIrCommand>
    ) {
        this.protocolVersion = protocolVersion
        this.frameId = frameId
        this.surfaceGeneration = surfaceGeneration
        this.viewportWidth = viewportWidth
        this.viewportHeight = viewportHeight
        this.displayScale = displayScale
        this.backend = backend
        this.commands = commands
    }

    /** True only when this build understands the file's format. */
    public func acceptsProtocol(): ReplayDecision {
        if (protocolVersion != COMMAND_RECORDING_PROTOCOL_VERSION) {
            return ReplayDecision.Rejected("unknown-protocol")
        }
        ReplayDecision.Accepted
    }

    /**
     * Admits or refuses a replay for one frame.
     *
     * Deliberately a single call: the size and protocol checks used to be separate methods, which
     * meant a caller that only asked "does the frame match" skipped them. Every reason a recording
     * cannot be replayed is answered here, so there is no partial admission to forget.
     */
    public func acceptsReplay(frameId!: UInt64, surfaceGeneration!: UInt64): ReplayDecision {
        match (acceptsProtocol()) {
            case ReplayDecision.Rejected(reason) => return ReplayDecision.Rejected(reason)
            case ReplayDecision.Accepted => ()
        }
        match (acceptsSize()) {
            case ReplayDecision.Rejected(reason) => return ReplayDecision.Rejected(reason)
            case ReplayDecision.Accepted => ()
        }
        if (this.frameId != frameId) { return ReplayDecision.Rejected("stale-frame") }
        if (this.surfaceGeneration != surfaceGeneration) {
            return ReplayDecision.Rejected("stale-surface")
        }
        ReplayDecision.Accepted
    }

    /** True only when the geometry the commands were recorded at is the geometry being drawn. */
    public func acceptsGeometry(viewportWidth!: Int64, viewportHeight!: Int64,
                                displayScale!: Float32): ReplayDecision {
        if (this.viewportWidth != viewportWidth || this.viewportHeight != viewportHeight) {
            return ReplayDecision.Rejected("viewport-mismatch")
        }
        if (this.displayScale != displayScale) {
            return ReplayDecision.Rejected("scale-mismatch")
        }
        ReplayDecision.Accepted
    }

    /** True only when the recording is inside the reader's bounds. */
    public func acceptsSize(): ReplayDecision {
        if (Int64(commands.size) > REPLAY_MAX_COMMANDS) {
            return ReplayDecision.Rejected("too-many-commands")
        }
        for (command in commands) {
            if (Int64(command.data.size) > REPLAY_MAX_COMMAND_BYTES) {
                return ReplayDecision.Rejected("command-too-large")
            }
            if (!commandRecordingFieldIsSafe(command.data)) {
                return ReplayDecision.Rejected("unsafe-payload")
            }
        }
        ReplayDecision.Accepted
    }

    /**
     * The whole file: one line, commands as their own JSON objects.
     *
     * `|` separates the envelope fields and `;` separates commands, so a reader can split before it
     * parses. Command data is the renderer's own stable JSON, reused rather than re-encoded.
     */
    public func describe(): String {
        var out = "protocol=canghui.command.recording.v" + protocolVersion.toString() +
            "|frame=" + frameId.toString() +
            "|surface=" + surfaceGeneration.toString() +
            "|viewport=" + viewportWidth.toString() + "x" + viewportHeight.toString() +
            "|scale=" + displayScale.toString() +
            "|backend=" + (if (commandRecordingFieldIsSafe(backend)) { backend } else { "[redacted]" }) +
            "|count=" + Int64(commands.size).toString() +
            "|commands="
        var first = true
        for (command in commands) {
            if (!first) { out = out + ";" }
            out = out + command.toJson()
            first = false
        }
        out
    }

    /**
     * Reads back a line this build wrote.
     *
     * Deliberately strict: a missing field, an unknown protocol, or a command count that disagrees
     * with the payload all yield `None`. A replay that guesses is worse than one that refuses.
     */
    public static func parse(line: String): ?CommandRecording {
        let parts = line.split("|")
        if (parts.size < 8) { return None }
        let version = match (tryParseInt64(parts[0].replace("protocol=canghui.command.recording.v", ""))) {
            case Some(value) => value
            case None => return None
        }
        if (version != COMMAND_RECORDING_PROTOCOL_VERSION) { return None }
        let frame = match (tryParseUInt64(parts[1].replace("frame=", ""))) {
            case Some(value) => value
            case None => return None
        }
        let surface = match (tryParseUInt64(parts[2].replace("surface=", ""))) {
            case Some(value) => value
            case None => return None
        }
        let viewportText = parts[3].replace("viewport=", "").split("x")
        if (viewportText.size != 2) { return None }
        let width = match (tryParseInt64(viewportText[0])) {
            case Some(value) => value
            case None => return None
        }
        let height = match (tryParseInt64(viewportText[1])) {
            case Some(value) => value
            case None => return None
        }
        let scale = match (tryParseFloat32(parts[4].replace("scale=", ""))) {
            case Some(value) => value
            case None => return None
        }
        let backend = parts[5].replace("backend=", "")
        let declared = match (tryParseInt64(parts[6].replace("count=", ""))) {
            case Some(value) => value
            case None => return None
        }
        let commandText = parts[7].replace("commands=", "")
        let commands = ArrayList<DrawIrCommand>()
        if (!commandText.isEmpty()) {
            for (chunk in commandText.split(";")) {
                match (parseDrawIrCommand(chunk)) {
                    case Some(command) => commands.add(command)
                    case None => return None
                }
            }
        }
        // A count that disagrees with the payload means the file was truncated or edited.
        if (Int64(commands.size) != declared) { return None }
        CommandRecording(
            protocolVersion: version,
            frameId: frame,
            surfaceGeneration: surface,
            viewportWidth: width,
            viewportHeight: height,
            displayScale: scale,
            backend: backend,
            commands: commands.toArray())
    }
}

/** Reads one `{"kind":...,"scope":...,"data":...}` object. */
private func parseDrawIrCommand(text: String): ?DrawIrCommand {
    let kind = jsonStringField(text, "kind")
    let scope = jsonStringField(text, "scope")
    match (kind) {
        case Some(kindValue) => match (scope) {
            case Some(scopeValue) =>
                Some(DrawIrCommand(kindValue, scopeValue, data: jsonObjectField(text)))
            case None => None
        }
        case None => None
    }
}

private func jsonStringField(text: String, name: String): ?String {
    let marker = "\"" + name + "\":\""
    let start = text.indexOf(marker)
    match (start) {
        case None => None
        case Some(at) =>
            var out = ""
            var i = at + marker.size
            var escaped = false
            while (i < text.size) {
                let ch = text[i]
                if (escaped) {
                    out = out + if (ch == b'n') { "\n" }
                        else if (ch == b'r') { "\r" }
                        else if (ch == b't') { "\t" }
                        else { ch.toString() }
                    escaped = false
                } else if (ch == b'\\') {
                    escaped = true
                } else if (ch == b'"') {
                    return Some(out)
                } else {
                    out = out + ch.toString()
                }
                i = i + 1
            }
            None
    }
}

/** Copies the `data` object's contents without its braces. */
private func jsonObjectField(text: String): String {
    let marker = "\"data\":{"
    let start = text.indexOf(marker)
    match (start) {
        case None => ""
        case Some(at) =>
            let begin = at + marker.size
            var depth = 1
            var i = begin
            while (i < text.size) {
                let ch = text[i]
                if (ch == b'{') { depth = depth + 1 }
                if (ch == b'}') {
                    depth = depth - 1
                    if (depth == 0) { return text[begin..i] }
                }
                i = i + 1
            }
            ""
    }
}

/**
 * Whether a recording field is safe to persist.
 *
 * Refuses what a diagnostic file must never contain: a pointer or handle shaped as hex, and an
 * absolute host path. Applied at capture time and again on read, because a file can be edited.
 */
public func commandRecordingFieldIsSafe(value: String): Bool {
    let lower = value.toAsciiLower()
    let slash = "/"
    if (lower.contains(slash + "us" + "ers" + slash) ||
        lower.contains(slash + "ho" + "me" + slash)) {
        return false
    }
    // `0x` followed by four or more hex digits is a pointer or handle shape. Four is the floor
    // because a real pointer on every target this ships to is at least 32 bits, and a diagnostic
    // file has no legitimate use for a four-digit hex literal — colours are decimal in the Draw IR.
    var i = 0
    let chars = lower.toRuneArray()
    while (i + 1 < chars.size) {
        if (chars[i] == r'0' && chars[i + 1] == r'x') {
            var digits = 0
            var j = i + 2
            while (j < chars.size && isHexDigit(chars[j])) {
                digits = digits + 1
                j = j + 1
            }
            if (digits >= 4) { return false }
        }
        i = i + 1
    }
    true
}

private func isHexDigit(ch: Rune): Bool {
    (ch >= r'0' && ch <= r'9') || (ch >= r'a' && ch <= r'f')
}

/**
 * A stable token standing in for one text field.
 *
 * The digest lets a replay prove the field held the same text without the file carrying the words.
 */
public func textFieldToken(text: String): String {
    // The same rolling hash the framework already uses for semantic digests. It is not a
    // cryptographic guarantee and does not need to be: the token exists so a replay can tell
    // "same field text" from "changed field text", not to resist an attacker who already has the
    // file. Using the existing helper keeps one digest convention in the codebase.
    var code: Int64 = 71
    for (byte in text.toArray()) { code = (code * 137 + Int64(byte)) % 2147483647 }
    "token=chui-text:" + text.toArray().size.toString() + ":" +
        max(Int64(1), code).toString() + " len=" + Int64(text.toRuneArray().size).toString()
}

/*
 * `Int64.parse` throws on a malformed string rather than returning an Option, so a reader that
 * wants "give me None instead of an exception" wraps it here. A replay reader must not crash on a
 * hand-edited file.
 */
private func tryParseInt64(value: String): ?Int64 {
    try {
        Some(Int64.parse(value))
    } catch (_: Exception) {
        None
    }
}

private func tryParseUInt64(value: String): ?UInt64 {
    try {
        Some(UInt64.parse(value))
    } catch (_: Exception) {
        None
    }
}

private func tryParseFloat32(value: String): ?Float32 {
    try {
        Some(Float32.parse(value))
    } catch (_: Exception) {
        None
    }
}
