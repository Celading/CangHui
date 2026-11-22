package chui.core

import sdl.{Rect, Size, UiEvent}

/*
 * The kit root value: one immutable bundle of design-system decisions, scoped to a subtree.
 *
 * Most of the nine values already lived somewhere in this framework — theme, typography, spacing,
 * motion, density, radii. What did not exist was a single value that carries them together and can
 * be replaced for a subtree without touching its siblings.
 *
 * Three constraints shape this file:
 *
 *   - "No mutable global singleton is allowed." So there is no global `currentKit` here. A value is
 *     reached through the `UiContext` of the widget being built, exactly as theme and typography
 *     already are. A second propagation mechanism would be a second source of truth.
 *   - introducing this must not change any existing rendering. `KitContext.standard()` assembles
 *     the current defaults, and tests pin that field by field against `Theme.light()`.
 *   - a value that nothing reads yet is a declaration, not a behaviour. Only `theme`, `typography`,
 *     `motionScale`, `density` and `lineHeight` correspond to decisions existing renderers already
 *     make; `spacingUnit`, `cornerRadius`, `symbols` and `accessibility` are stated here so the
 *     control-level pass has somewhere to read them from. Nothing in this file changes a pixel.
 *
 * The scope wrapper is `withKitScope`, the same shape `withTypographyEnvironment` uses: push, run,
 * restore, including on the throw path. An `enter`/`exit` pair would leave the stack unbalanced if
 * anything between them threw.
 */

/**
 * Where symbols come from.
 *
 * `Application` means the app draws its own glyphs. It is deliberately not called `None`: `Option`
 * already owns that constructor in `std.core`, and a second `None` in this package makes every
 * unqualified `None` in every importing package ambiguous — which is exactly how this file first
 * broke `chui.host`.
 */
public enum SymbolProviderPolicy <: Equatable<SymbolProviderPolicy> {
    | System
    | Application

    public func name(): String {
        match (this) {
            case System => "system"
            case Application => "application"
        }
    }

    public operator func ==(other: SymbolProviderPolicy): Bool { this.name() == other.name() }

    public operator func !=(other: SymbolProviderPolicy): Bool { !(this == other) }
}

/** How the subtree should present itself to someone who cannot see it well or move precisely. */
public enum AccessibilityPolicy <: Equatable<AccessibilityPolicy> {
    | Standard
    | ReducedMotion
    | HighContrast

    public func name(): String {
        match (this) {
            case Standard => "standard"
            case ReducedMotion => "reduced_motion"
            case HighContrast => "high_contrast"
        }
    }

    public operator func ==(other: AccessibilityPolicy): Bool { this.name() == other.name() }

    public operator func !=(other: AccessibilityPolicy): Bool { !(this == other) }
}

/**
 * An immutable bundle of design-system decisions for one subtree.
 *
 * Every field is a `let`. A kit that could be mutated after construction would make "which kit was
 * this widget built with" unanswerable, and that question is the whole reason the value exists.
 */
public struct KitContext {
    public let theme: Theme
    public let typography: TypographyEnvironment
    /** Base grid step. A declaration for the control-level pass; no renderer reads it yet. */
    public let spacingUnit: Float32
    /**
     * Corner radius override.
     *
     * `None` inherits `theme.controlRadius`, the same way `ComponentShape` inherits the semantic
     * theme radii rather than restating them. An override is clamped at zero by `init`.
     */
    public let cornerRadius: ?Float32
    /**
     * Multiplier on framework-chosen motion.
     *
     * `1.0` is `MotionLevel.Standard.amplitude()`, so the default is not a new number — it is the
     * existing one, named.
     */
    public let motionScale: Float32
    public let density: ControlDensity
    public let symbols: SymbolProviderPolicy
    public let accessibility: AccessibilityPolicy
    /**
     * Line-height policy, reusing `TextLineHeight` from the typography contract.
     *
     * Deliberately not a second enum: two descriptions of line height would drift, and the
     * degradation semantics (`degradedFrom`) already live on that one.
     */
    public let lineHeight: TextLineHeight

    public init(
        theme!: Theme = Theme.light(),
        typography!: TypographyEnvironment = TypographyEnvironment(),
        spacingUnit!: Float32 = 4.0,
        cornerRadius!: ?Float32 = None,
        motionScale!: Float32 = 1.0,
        density!: ControlDensity = ControlDensity.Comfortable,
        symbols!: SymbolProviderPolicy = SymbolProviderPolicy.System,
        accessibility!: AccessibilityPolicy = AccessibilityPolicy.Standard,
        lineHeight!: TextLineHeight = TextLineHeight.Natural
    ) {
        this.theme = theme
        this.typography = typography
        this.spacingUnit = max(0.0, spacingUnit)
        this.cornerRadius = normalizeKitRadius(cornerRadius)
        this.motionScale = max(0.0, motionScale)
        this.density = density
        this.symbols = symbols
        this.accessibility = accessibility
        this.lineHeight = lineHeight
    }

    /**
     * The defaults, assembled so that introducing this value changes nothing.
     *
     * `0` spacing or radius would be a silent layout collapse, so nothing here defaults to zero:
     * density is `Comfortable` because that is what `ButtonLayoutStyle()` already is, and radius
     * resolves through the theme instead of being restated here.
     */
    public static func standard(): KitContext { KitContext() }

    /** The radius this kit actually uses: the override, else the theme's control radius. */
    public func resolvedCornerRadius(): Float32 {
        match (cornerRadius) {
            case Some(value) => value
            case None => theme.controlRadius
        }
    }

    /** The hit target this kit promises, which is the density's promise and not a second number. */
    public func minimumHitTarget(): Float32 { density.minimumHitTarget() }

    /** True when motion should be suppressed for this subtree. */
    public func suppressesMotion(): Bool {
        accessibility == AccessibilityPolicy.ReducedMotion || motionScale <= 0.0
    }

    /** One stable line, so a receipt can name the kit a screen was built with. */
    public func describe(): String {
        "protocol=canghui.kit.v1" +
        " spacing=" + spacingUnit.toString() +
        " radius=" + resolvedCornerRadius().toString() +
        " motion=" + motionScale.toString() +
        " density=" + kitDensityName(density) +
        " symbols=" + symbols.name() +
        " accessibility=" + accessibility.name() +
        " line_height=" + lineHeight.label()
    }
}

/**
 * A subtree whose descendants resolve a different kit.
 *
 * `withKitScope` in `UiContext` is what makes the value visible; this widget only decides where the
 * scope begins and ends. Restoration happens on the throw path too, or one failing widget would
 * poison every sibling built afterwards.
 *
 * Layout and focus traits forward to the child unchanged. A scope is not a layout participant and
 * not an interaction owner: turning it into one would change where a proxy value sits in the tree.
 */
public class KitScope <: Widget {
    private let child: Widget
    private let kitValue: KitContext

    public init(kit: KitContext, body!: () -> Unit) {
        this.kitValue = kit
        this.child = buildChild(body)
        emit(this)
    }

    public func measure(ctx: UiContext, available: Size): Size {
        ctx.withKitScope(kitValue) {=> child.measure(ctx, available) }
    }

    public func layout(ctx: UiContext, rect: Rect): Unit {
        ctx.withKitScope(kitValue) {=> child.layout(ctx, rect) }
    }

    public func draw(ctx: UiContext): Unit {
        ctx.withKitScope(kitValue) {=> child.draw(ctx) }
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        ctx.withKitScope(kitValue) {=> child.handle(ctx, event) }
    }

    public func isFlexible(): Bool { child.isFlexible() }

    public func flexWeight(): Float32 { child.flexWeight() }

    public func acceptsStretch(axis: Axis): Bool { child.acceptsStretch(axis) }

    public func participatesInLayout(): Bool { child.participatesInLayout() }

    public func focusableId(): ?String { child.focusableId() }

    public func focusableIds(): Array<String> { child.focusableIds() }

    public func interactionOwnerIds(): Array<String> { child.interactionOwnerIds() }
}

/**
 * The name of a density, for receipts.
 *
 * A free function because the enum lives in `button_style.cj` and Cangjie has no extension blocks;
 * adding a member there would edit a file this packet has no reason to touch. Public because the
 * same string is what a receipt prints, so a caller must be able to produce it too.
 */
public func kitDensityName(value: ControlDensity): String {
    match (value) {
        case ControlDensity.Compact => "compact"
        case ControlDensity.Comfortable => "comfortable"
        case ControlDensity.Touch => "touch"
    }
}

private func normalizeKitRadius(value: ?Float32): ?Float32 {
    match (value) {
        case Some(radius) => Some(max(0.0, radius))
        case None => None
    }
}
