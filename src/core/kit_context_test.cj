package chui.core

import sdl.{Rect, Renderer, Size, UiEvent}

/*
 * K1–K4 acceptance: the kit is immutable, there is no global singleton, a scope covers exactly its
 * subtree, and `standard()` assembles today's defaults rather than inventing new ones.
 *
 * K6 ("standard() must not change existing rendering") is pinned by comparing `standard()` field by
 * field against the values existing code already uses — `Theme.light()`, an empty
 * `TypographyEnvironment`, `ButtonLayoutStyle()`'s density, `MotionLevel.Standard.amplitude()`. A
 * number that disagreed with one of those would silently re-style everything on adoption.
 */

private class KitCapture <: Widget {
    var captured: ?KitContext = None
    var depthDuringDraw: Int64 = -1

    init() { emit(this) }

    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(ctx: UiContext): Unit {
        captured = ctx.kit()
        depthDuringDraw = ctx.kitScopeDepth()
    }
    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

@Test
func standardKitAssemblesExistingDefaults(): Unit {
    // K6: adopting the kit must not restyle anything. Every default is checked against the value
    // the framework already resolves to, not against a restatement of itself.
    let kit = KitContext.standard()
    @Expect(kitDensityName(kit.density), "comfortable")
    @Expect(kit.density.minimumHitTarget(), Float32(38.0))
    @Expect(kit.resolvedCornerRadius(), Theme.light().controlRadius)
    @Expect(kit.motionScale, MotionLevel.Standard.amplitude())
    @Expect(kit.lineHeight.label(), "natural")
    @Expect(kit.symbols, SymbolProviderPolicy.System)
    @Expect(kit.accessibility, AccessibilityPolicy.Standard)
    @Expect(kit.typography.bold.isNone())
    @Expect(!kit.suppressesMotion())
}

@Test
func standardKitRendersIdenticallyToAnUnscopedContext(): Unit {
    // The strong form of K6: a widget built outside any scope and the same widget inside
    // `standard()` must see the same kit. If they differ, adoption changes rendering somewhere.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let unscoped = ctx.kit()
    let capture = KitCapture()
    let scope = KitScope(KitContext.standard()) {=> emit(capture) }
    scope.draw(ctx)
    let inside = capture.captured.getOrThrow()
    @Expect(inside.describe(), unscoped.describe())
    @Expect(ctx.kitScopeDepth(), 0)
}

@Test
func kitIsImmutable(): Unit {
    // K1: every field is a `let`. There is no setter to call, so the check is that the same value
    // observed twice describes the same thing even after a nested scope ran in between.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let before = ctx.kit().describe()
    let override = KitContext(theme: Theme.dark(), density: ControlDensity.Compact, motionScale: 0.0)
    ctx.withKitScope(override) {=> @Expect(ctx.kit().describe() != before) }
    @Expect(ctx.kit().describe(), before)
}

@Test
func thereIsNoGlobalMutableKit(): Unit {
    // K2: two contexts must be able to hold different kits at the same time. A global singleton
    // would make the second one clobber the first, which is exactly the failure mode the ticket
    // forbids — so this asserts the two are independent.
    let first = UiContext(Renderer.headless(), Theme.light())
    let second = UiContext(Renderer.headless(), Theme.dark())
    first.withKitScope(KitContext(density: ControlDensity.Compact)) {=>
        second.withKitScope(KitContext(density: ControlDensity.Touch)) {=>
            @Expect(kitDensityName(first.kit().density), "compact")
            @Expect(kitDensityName(second.kit().density), "touch")
        }
        @Expect(kitDensityName(first.kit().density), "compact")
    }
}

@Test
func scopeOverrideDoesNotLeakToSiblings(): Unit {
    // K3: the scope is opened for one phase only, so a sibling widget that runs after it must see
    // the outer kit. A leaked override is the hardest style bug to find.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let outer = KitContext(spacingUnit: 4.0)
    let inner = KitContext(spacingUnit: 12.0)
    ctx.withKitScope(outer) {=>
        ctx.withKitScope(inner) {=>
            @Expect(ctx.kit().spacingUnit, Float32(12.0))
        }
        // The sibling phase, after the inner scope closed.
        @Expect(ctx.kit().spacingUnit, Float32(4.0))
    }
}

@Test
func scopeRestoresEvenWhenTheBodyThrows(): Unit {
    // K3, throw path. A scope that only pops on success leaves the stack dirty for every sibling
    // built afterwards — the poisoning is silent and shows up as a styling bug three widgets later.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let before = ctx.kit().describe()
    try {
        ctx.withKitScope(KitContext(density: ControlDensity.Compact)) {=>
            throw IllegalArgumentException("body failed")
        }
    } catch (_: IllegalArgumentException) {
        ()
    }
    @Expect(ctx.kitScopeDepth(), 0)
    @Expect(ctx.kit().describe(), before)
}

@Test
func kitScopeWidgetAppliesToItsSubtreeOnly(): Unit {
    // K4 as a widget: drawing through `KitScope` gives the child the override, and the context is
    // back to standard once the draw returns.
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let override = KitContext(density: ControlDensity.Touch, symbols: SymbolProviderPolicy.Application)
    let inside = captureDraw(ctx, override)
    @Expect(kitDensityName(inside.captured.getOrThrow().density), "touch")
    @Expect(inside.captured.getOrThrow().symbols, SymbolProviderPolicy.Application)
    @Expect(inside.depthDuringDraw, 1)
    @Expect(ctx.kitScopeDepth(), 0)
    @Expect(kitDensityName(ctx.kit().density), "comfortable")
}

private func captureDraw(ctx: UiContext, kit: KitContext): KitCapture {
    let capture = KitCapture()
    let scope = KitScope(kit) {=> emit(capture) }
    scope.draw(ctx)
    capture
}

@Test
func lineHeightReusesTheTypographyContract(): Unit {
    // K5: one line-height type, not a second enum. The kit exposes the same enum the typography
    // contract already uses, so `degradedFrom` and the minimum/exact semantics stay in one place.
    let exact = KitContext(lineHeight: TextLineHeight.Exact(24.0))
    @Expect(exact.lineHeight.label(), "exact")
    let minimum = KitContext(lineHeight: TextLineHeight.Minimum(18.0))
    @Expect(minimum.lineHeight.label(), "minimum")
    @Expect(minimum.lineHeight == TextLineHeight.Minimum(18.0))
    @Expect(minimum.lineHeight != TextLineHeight.Minimum(19.0))
}

@Test
func reducedMotionSuppressesRegardlessOfScale(): Unit {
    let policy = KitContext(accessibility: AccessibilityPolicy.ReducedMotion)
    @Expect(policy.suppressesMotion())
    // High contrast is not a motion reduction.
    @Expect(!KitContext(accessibility: AccessibilityPolicy.HighContrast).suppressesMotion())
    @Expect(KitContext(motionScale: 0.0).suppressesMotion())
    @Expect(!KitContext(motionScale: 0.5).suppressesMotion())
}

@Test
func negativeNumbersAreClampedNotStored(): Unit {
    // A zero spacing unit or negative radius is a layout collapse waiting to happen, so `init`
    // clamps instead of trusting the caller.
    let kit = KitContext(spacingUnit: -4.0, cornerRadius: -2.0, motionScale: -1.0)
    @Expect(kit.spacingUnit, Float32(0.0))
    @Expect(kit.resolvedCornerRadius(), Float32(0.0))
    @Expect(kit.motionScale, Float32(0.0))
    // No override still resolves through the theme rather than collapsing to zero.
    @Expect(KitContext().resolvedCornerRadius(), Theme.light().controlRadius)
}

@Test
func describeIsASingleStableLine(): Unit {
    let text = KitContext.standard().describe()
    @Expect(text.contains("protocol=canghui.kit.v1"))
    @Expect(text.contains("density=comfortable"))
    @Expect(text.contains("symbols=system"))
    @Expect(text.contains("accessibility=standard"))
    @Expect(text.contains("line_height=natural"))
    @Expect(!text.contains("\n"))
}
