package chui.core

import std.collection.ArrayList

/*
 * Typography contract: where a measurement came from, and what a line height may promise.
 *
 * The constraint that shapes this file: `Renderer` exposes `textWidth`/`textHeight` and nothing
 * else. The internal metric struct carries width and height only; ascent and descent exist inside
 * the macOS backend (`mac_text_line.cj`) and never surface. So "Natural line height uses the actual
 * ascent, descent and leading" cannot be honoured without changing vendored `sdl/`, which is out of
 * scope here.
 *
 * The honest response is not to invent an ascent. It is to make the measurement's provenance part
 * of the contract, and to DEGRADE a policy that needs data we do not have — naming the degradation
 * so a receipt can say "Natural was asked for and Minimum was given, because the metric is an
 * estimate".
 *
 * The same reasoning covers font features and writing modes: neither is implemented, so both report
 * `Unsupported` rather than silently behaving like the default.
 */

/** Where a text measurement came from. */
public enum TextMetricSource <: Equatable<TextMetricSource> {
    /** Measured against the real font backend. */
    | Provider
    /** Estimated arithmetically because no backend was available. */
    | Estimated

    public func name(): String {
        match (this) {
            case Provider => "provider"
            case Estimated => "estimated"
        }
    }

    public operator func ==(other: TextMetricSource): Bool { this.name() == other.name() }

    public operator func !=(other: TextMetricSource): Bool { !(this == other) }
}

/**
 * One text measurement, with provenance.
 *
 * `ascent` and `descent` are optional because the current renderer does not report them. An
 * estimate is therefore visibly an estimate: absent ascent rather than a plausible fraction of the
 * height. When `sdl/` starts surfacing real vertical metrics, the construction site fills them and
 * this contract does not change.
 */
public struct TextMetrics {
    public let width: Float32
    public let height: Float32
    public let ascent: ?Float32
    public let descent: ?Float32
    public let source: TextMetricSource

    public init(
        width!: Float32,
        height!: Float32,
        ascent!: ?Float32 = None<Float32>,
        descent!: ?Float32 = None<Float32>,
        source!: TextMetricSource = TextMetricSource.Estimated
    ) {
        this.width = width
        this.height = height
        this.ascent = ascent
        this.descent = descent
        this.source = source
    }

    /** True when the vertical metrics needed for a natural line box are present. */
    public func hasVerticalMetrics(): Bool { ascent.isSome() && descent.isSome() }

    public func describe(): String {
        "source=" + source.name() + " width=" + width.toString() + " height=" + height.toString() +
        " ascent=" + (if (ascent.isSome()) { "present" } else { "unverified" }) +
        " descent=" + (if (descent.isSome()) { "present" } else { "unverified" })
    }
}

/**
 * How tall a line box should be.
 *
 * The three shapes are the ones the intake order named. Only `Minimum` and `Exact` can be honoured
 * with a height alone; `Natural` needs vertical metrics and says so when they are missing.
 */
public enum TextLineHeight <: Equatable<TextLineHeight> {
    /** Actual ascent + descent + leading. Degrades to `Minimum` without vertical metrics. */
    | Natural
    /** A lower bound that never clips the ink. */
    | Minimum(Float32)
    /** A fixed height; clipping is reported rather than hidden. */
    | Exact(Float32)

    public func label(): String {
        match (this) {
            case Natural => "natural"
            case Minimum(_) => "minimum"
            case Exact(_) => "exact"
        }
    }

    public operator func ==(other: TextLineHeight): Bool {
        match ((this, other)) {
            case (Natural, Natural) => true
            case (Minimum(a), Minimum(b)) => a == b
            case (Exact(a), Exact(b)) => a == b
            case _ => false
        }
    }

    public operator func !=(other: TextLineHeight): Bool { !(this == other) }
}

/**
 * Outcome of resolving a line-height policy against a measurement.
 *
 * `degradedFrom` is the important field: it records that the caller asked for something this
 * environment cannot deliver. A silent fallback would make a vertical-rhythm bug look like a
 * rounding difference.
 */
public struct TextLineHeightResult {
    public let lineHeight: Float32
    public let clipped: Bool
    public let degradedFrom: ?TextLineHeight

    public init(lineHeight: Float32, clipped!: Bool = false,
        degradedFrom!: ?TextLineHeight = None<TextLineHeight>) {
        this.lineHeight = lineHeight
        this.clipped = clipped
        this.degradedFrom = degradedFrom
    }

    public func describe(): String {
        let degraded = match (degradedFrom) {
            case Some(value) => value.label()
            case None => "none"
        }
        "line_height=" + lineHeight.toString() +
        " clipped=" + (if (clipped) { "yes" } else { "no" }) +
        " degraded_from=" + degraded
    }
}

/**
 * Resolves a line-height policy against a measurement.
 *
 * `Natural` with real vertical metrics is ascent + descent; without them it degrades to the
 * measured height, which is the closest defensible number, and says what it degraded from.
 * `Minimum` never returns less than the content height: a lower bound that clips is not a lower
 * bound. `Exact` returns exactly what was asked and reports clipping when the content does not fit.
 */
public func resolveLineHeight(policy: TextLineHeight, metrics: TextMetrics): TextLineHeightResult {
    match (policy) {
        case Natural =>
            if (metrics.hasVerticalMetrics()) {
                let ascent = metrics.ascent.getOrThrow()
                let descent = metrics.descent.getOrThrow()
                TextLineHeightResult(max(ascent + descent, metrics.height))
            } else {
                // Degraded, and labelled: the caller can tell this is not the natural box.
                TextLineHeightResult(metrics.height, degradedFrom: Some(TextLineHeight.Natural))
            }
        case Minimum(requested) =>
            let floor = max(requested, metrics.height)
            TextLineHeightResult(floor)
        case Exact(requested) =>
            let clipped = requested < metrics.height
            TextLineHeightResult(requested, clipped: clipped)
    }
}

/** One OpenType feature a caller may ask for. */
public enum FontFeature <: Equatable<FontFeature> {
    | TabularFigures
    | ProportionalFigures
    | OldStyleFigures
    | StandardLigatures
    | Kerning
    | SmallCaps

    public func code(): Int64 {
        match (this) {
            case TabularFigures => 0
            case ProportionalFigures => 1
            case OldStyleFigures => 2
            case StandardLigatures => 3
            case Kerning => 4
            case SmallCaps => 5
        }
    }

    public operator func ==(other: FontFeature): Bool { this.code() == other.code() }

    public operator func !=(other: FontFeature): Bool { !(this == other) }
}

public func fontFeatureName(feature: FontFeature): String {
    match (feature) {
        case FontFeature.TabularFigures => "tabular_figures"
        case FontFeature.ProportionalFigures => "proportional_figures"
        case FontFeature.OldStyleFigures => "old_style_figures"
        case FontFeature.StandardLigatures => "standard_ligatures"
        case FontFeature.Kerning => "kerning"
        case FontFeature.SmallCaps => "small_caps"
    }
}

/** Every feature, in code order. */
public let FONT_FEATURE_ALL: Array<FontFeature> = [
    FontFeature.TabularFigures,
    FontFeature.ProportionalFigures,
    FontFeature.OldStyleFigures,
    FontFeature.StandardLigatures,
    FontFeature.Kerning,
    FontFeature.SmallCaps,
]

/** What happened to a requested feature. */
public enum FontFeatureStatus <: Equatable<FontFeatureStatus> {
    /** The backend applied it. */
    | Enabled
    /** The backend does not implement it. Reported, never silently ignored. */
    | Unsupported

    public func name(): String {
        match (this) {
            case Enabled => "enabled"
            case Unsupported => "unsupported"
        }
    }

    public operator func ==(other: FontFeatureStatus): Bool { this.name() == other.name() }

    public operator func !=(other: FontFeatureStatus): Bool { !(this == other) }
}

/**
 * A set of requested features.
 *
 * Every feature currently resolves to `Unsupported`: the renderer has no OpenType feature switches.
 * That is a truthful report, not a placeholder — a caller learns "asked and did not get it" instead
 * of shipping a screen whose digits silently do not line up.
 */
public class FontFeatureSet {
    private let requested = ArrayList<FontFeature>()

    public init(features!: Array<FontFeature> = Array<FontFeature>()) {
        for (feature in features) {
            if (!contains(feature)) { requested.add(feature) }
        }
    }

    public func contains(feature: FontFeature): Bool {
        for (existing in requested) {
            if (existing == feature) { return true }
        }
        false
    }

    public func count(): Int64 { requested.size }

    public func requestedFeatures(): Array<FontFeature> { requested.toArray() }

    /**
     * Status of one feature.
     *
     * A feature that was never requested is `Unsupported` too: the answer to "may I rely on
     * tabular figures here" does not depend on having asked.
     */
    public func status(feature: FontFeature): FontFeatureStatus {
        FontFeatureStatus.Unsupported
    }

    /** True only when every requested feature is enabled. */
    public func allEnabled(): Bool {
        for (feature in requested) {
            if (status(feature) != FontFeatureStatus.Enabled) { return false }
        }
        true
    }

    /** Stable single line naming each requested feature and its status. */
    public func describe(): String {
        if (requested.isEmpty()) { return "features=none" }
        var out = "features="
        var first = true
        for (feature in requested) {
            if (!first) { out += "," }
            out += fontFeatureName(feature) + ":" + status(feature).name()
            first = false
        }
        out
    }
}

/** One writing mode a caller may ask for. */
public enum WritingMode <: Equatable<WritingMode> {
    | HorizontalTb
    | VerticalRl

    public func name(): String {
        match (this) {
            case HorizontalTb => "horizontal_tb"
            case VerticalRl => "vertical_rl"
        }
    }

    public operator func ==(other: WritingMode): Bool { this.name() == other.name() }

    public operator func !=(other: WritingMode): Bool { !(this == other) }
}

/**
 * Whether a writing mode is implemented.
 *
 * Only horizontal top-to-bottom exists. Vertical is reported unsupported rather than laid out
 * horizontally: a sideways paragraph is a much louder failure than an honest refusal.
 */
public func writingModeStatus(mode: WritingMode): FontFeatureStatus {
    match (mode) {
        case HorizontalTb => FontFeatureStatus.Enabled
        case VerticalRl => FontFeatureStatus.Unsupported
    }
}
