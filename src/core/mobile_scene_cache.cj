package chui.core

import sdl.DrawIrCommand

/**
 * Inputs that can change the deterministic command layer of one mobile retained scene.
 *
 * The key is deliberately explicit instead of a free-form consumer revision. A product may omit
 * a generic revision by accident; a missing field here is a compile-time decision. `surface`
 * generation is not repeated in this value because `MobileWidgetRuntime` owns the live generation
 * and adds it during comparison.
 */
public struct MobileSceneCacheKey {
    public let logicalWidth: Float32
    public let logicalHeight: Float32
    public let displayScale: Float32
    public let theme: String
    public let sourceGeneration: UInt64
    public let lyricLayoutRevision: String
    public let lyricContentRevision: String
    public let translationRevision: String
    public let clipIdentity: String
    public let transformIdentity: String

    public init(
        logicalWidth: Float32,
        logicalHeight: Float32,
        theme!: String,
        sourceGeneration!: UInt64,
        lyricLayoutRevision!: String,
        lyricContentRevision!: String,
        translationRevision!: String,
        clipIdentity!: String,
        transformIdentity!: String,
        displayScale!: Float32 = 1.0
    ) {
        if (logicalWidth <= 0.0 || logicalWidth != logicalWidth ||
            logicalHeight <= 0.0 || logicalHeight != logicalHeight) {
            throw IllegalArgumentException("mobile scene cache dimensions must be finite and positive")
        }
        if (displayScale <= 0.0 || displayScale != displayScale) {
            throw IllegalArgumentException("mobile scene cache display scale must be finite and positive")
        }
        this.logicalWidth = logicalWidth
        this.logicalHeight = logicalHeight
        this.displayScale = displayScale
        this.theme = theme
        this.sourceGeneration = sourceGeneration
        this.lyricLayoutRevision = lyricLayoutRevision
        this.lyricContentRevision = lyricContentRevision
        this.translationRevision = translationRevision
        this.clipIdentity = clipIdentity
        this.transformIdentity = transformIdentity
    }

    /** A stable invalidation reason, or empty when this key equals `other`. */
    public func invalidationReason(other: MobileSceneCacheKey): String {
        if (logicalWidth != other.logicalWidth || logicalHeight != other.logicalHeight) {
            return "size"
        }
        if (displayScale != other.displayScale) { return "scale" }
        if (theme != other.theme) { return "theme" }
        if (sourceGeneration != other.sourceGeneration) { return "source-generation" }
        if (lyricLayoutRevision != other.lyricLayoutRevision) { return "lyric-layout" }
        if (lyricContentRevision != other.lyricContentRevision) { return "lyric-content" }
        if (translationRevision != other.translationRevision) { return "translation" }
        if (clipIdentity != other.clipIdentity) { return "clip" }
        if (transformIdentity != other.transformIdentity) { return "transform" }
        ""
    }

    /** Stable receipt identity. This is diagnostic data, not a provider resource key. */
    public func cacheKey(): String {
        // Keep the diagnostic digest inside a checked-arithmetic-safe range. This identifies
        // invalidation inputs; it is not a cryptographic hash or provider resource key.
        var hash: Int64 = 37
        hash = mobileSceneHashPart(hash, logicalWidth.toString())
        hash = mobileSceneHashPart(hash, logicalHeight.toString())
        hash = mobileSceneHashPart(hash, displayScale.toString())
        hash = mobileSceneHashPart(hash, theme)
        hash = mobileSceneHashPart(hash, sourceGeneration.toString())
        hash = mobileSceneHashPart(hash, lyricLayoutRevision)
        hash = mobileSceneHashPart(hash, lyricContentRevision)
        hash = mobileSceneHashPart(hash, translationRevision)
        hash = mobileSceneHashPart(hash, clipIdentity)
        hash = mobileSceneHashPart(hash, transformIdentity)
        "mobile-scene-${mobileSceneHashHex(hash)}"
    }
}

/** Why the last retained scene was built, reused, or rebuilt. */
public enum MobileSceneCacheStatus <: Equatable<MobileSceneCacheStatus> {
    | Built
    | Reused
    | Invalidated

    public operator func ==(other: MobileSceneCacheStatus): Bool {
        mobileSceneCacheStatusCode(this) == mobileSceneCacheStatusCode(other)
    }

    public operator func !=(other: MobileSceneCacheStatus): Bool {
        !(this == other)
    }
}

private func mobileSceneCacheStatusCode(value: MobileSceneCacheStatus): Int64 {
    match (value) {
        case MobileSceneCacheStatus.Built => 0
        case MobileSceneCacheStatus.Reused => 1
        case MobileSceneCacheStatus.Invalidated => 2
    }
}

/** Stable diagnostic spelling for protocol output. */
public func mobileSceneCacheStatusName(value: MobileSceneCacheStatus): String {
    match (value) {
        case MobileSceneCacheStatus.Built => "built"
        case MobileSceneCacheStatus.Reused => "reused"
        case MobileSceneCacheStatus.Invalidated => "invalidated"
    }
}

/**
 * Framework-side receipt for one retained-scene frame.
 *
 * The recording renderer owns no GPU texture. Caching the deterministic command layer is an
 * honest device-free capability; the iOS presenter may additionally cache the static command
 * raster while the generic report remains complete and replayable.
 */
public struct MobileSceneCacheReceipt {
    public let status: MobileSceneCacheStatus
    public let invalidationReason: String
    public let key: String
    public let surfaceGeneration: UInt64
    public let staticCommandCount: Int64
    public let dynamicCommandCount: Int64
    public let keyValue: ?MobileSceneCacheKey

    public init(
        status: MobileSceneCacheStatus,
        invalidationReason: String,
        key: String,
        surfaceGeneration: UInt64,
        staticCommandCount: Int64,
        dynamicCommandCount: Int64,
        keyValue!: ?MobileSceneCacheKey = None<MobileSceneCacheKey>
    ) {
        this.status = status
        this.invalidationReason = invalidationReason
        this.key = key
        this.surfaceGeneration = surfaceGeneration
        this.staticCommandCount = staticCommandCount
        this.dynamicCommandCount = dynamicCommandCount
        this.keyValue = keyValue
    }

    /** True only for a command-layer cache hit; it never claims GPU target reuse. */
    public func reused(): Bool { status == MobileSceneCacheStatus.Reused }

    /**
     * Stable protocol fragment consumed by the native presenter.
     *
     * `staticCommandCount` excludes the leading `scene.begin`. The complete Draw
     * IR keeps that command followed by the retained static range and then the
     * dynamic suffix.
     */
    public func toJson(displayScale!: Float32 = 1.0): String {
        let statusName = mobileSceneCacheStatusName(status)
        "{\"protocol\":\"canghui.mobile-scene-cache.v1\",\"mode\":\"command-layer-replay\"," +
            "\"status\":\"${statusName}\",\"invalidationReason\":\"" +
            mobileSceneJsonEscape(invalidationReason) + "\",\"key\":\"" +
            mobileSceneJsonEscape(key) + "\",\"surfaceGeneration\":${surfaceGeneration}," +
            "\"staticCommandCount\":${staticCommandCount}," +
            "\"dynamicCommandCount\":${dynamicCommandCount}," +
            "\"cachedDisplayScale\":${displayScale}," +
            "\"gpuTarget\":\"unavailable\"," +
            "\"degradation\":\"static-command-layer-with-complete-redraw\"," +
            "\"staticContentRetained\":true,\"dynamicContentRetained\":false}"
    }
}

/** Static command prefix, bounded by the actual recorded command array. */
internal func mobileSceneCommandRange(
    commands: Array<DrawIrCommand>,
    start: Int64,
    end: Int64
): Array<DrawIrCommand> {
    let left = max(Int64(0), min(start, Int64(commands.size)))
    let right = max(left, min(end, Int64(commands.size)))
    Array<DrawIrCommand>(right - left, {index => commands[left + index]})
}

/** Merge a retained static range after this frame's scene-open command. */
internal func mergeMobileSceneCommands(
    current: Array<DrawIrCommand>,
    retained: Array<DrawIrCommand>
): Array<DrawIrCommand> {
    if (current.isEmpty()) { return retained }
    let total = current.size + retained.size
    Array<DrawIrCommand>(total, {index =>
        if (index == 0) {
            current[index]
        } else if (index <= retained.size) {
            retained[index - 1]
        } else {
            current[index - retained.size]
        }
    })
}

private func mobileSceneHashPart(seed: Int64, text: String): Int64 {
    var hash = seed
    for (byte in text.toArray()) {
        // 131 * (2^31 - 1) is below Int64.Max, so checked arithmetic cannot overflow here.
        hash = ((hash * 131) + Int64(byte)) & 2147483647
    }
    (hash * 137 + 31) & 2147483647
}

private func mobileSceneHashHex(value: Int64): String {
    let runes = "0123456789abcdef".toRuneArray()
    var out = ""
    var shift = 28
    while (shift >= 0) {
        let nibble = (value >> shift) & Int64(0xF)
        out += runes[Int64(nibble)].toString()
        shift -= 4
    }
    out
}

private func mobileSceneJsonEscape(value: String): String {
    var out = ""
    for (rune in value.toRuneArray()) {
        let code = UInt32(rune)
        if (code == 34) {
            out += "\\\""
        } else if (code == 92) {
            out += "\\\\"
        } else if (code == 10) {
            out += "\\n"
        } else if (code == 13) {
            out += "\\r"
        } else if (code == 9) {
            out += "\\t"
        } else if (code < 32) {
            out += " "
        } else {
            out += rune.toString()
        }
    }
    out
}
