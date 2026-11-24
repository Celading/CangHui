package chui.core

import sdl.{IconName, Renderer, Size}

/*
 * KitScope density counterexamples, driven through a real Button.
 *
 * `KitContext` shipped with eleven passing tests and no production reader: `ctx.kit()` was never
 * called outside tests, so a scope's density changed a value nobody consulted and every control
 * kept using the theme's recipe. These assertions go through `Button.measure`, which is the
 * geometry a user's finger actually meets.
 *
 * Precedence under test: an explicit `theme.components.buttonLayout` wins over the scope's
 * density, because a product writing that line made a decision and a scope default must not
 * outrank it.
 */

/**
 * A mutable box for `withKitScope`'s body to write its result into.
 *
 * `withKitScope<T>(value:body: () -> T)` needs the lambda to *return* the measurement, and in this
 * language a lambda that returns a value captured from an enclosing `var` is not the obstacle —
 * the obstacle is that `Size` is what we want out and the body is the only place that sees the
 * scoped context. Assigning to an object field sidesteps the capture rule that forbids writing to a
 * captured local, and keeps the assertions reading as one line each.
 *
 * The widget conformance is unused: this class is never added to a tree. It is a struct-with-
 * mutation that the language will not let us declare as a local `var` inside the lambda.
 */
private class MeasureBox {
    var measured = Size.zero()
}

/** Measures one button inside an optional scope. */
private func measureButton(
    density: ?ControlDensity,
    theme!: ?Theme = None): Float32 {
    let baseTheme = match (theme) {
        case Some(value) => value
        case None => Theme.light()
    }
    let ctx = UiContext(Renderer.headless(), baseTheme)
    let box = MeasureBox()
    let run = {=>
        box.measured = Button("保存", {=> ()}).measure(ctx, Size(300.0, 200.0))
    }
    match (density) {
        case Some(value) => ctx.withKitScope(KitContext(density: value), run)
        case None => run()
    }
    box.measured.h
}

/**
 * Measures the width an icon-only `IconButton` takes inside an optional scope.
 *
 * Width, not height, because `IconButton.measure` computes an icon-only button's *width* from
 * `iconOnlySize` while its height comes from `minHeight`. Asserting the height would pass even if
 * `iconOnlySize` were never wired, which is exactly the defect these tests exist to catch.
 */
private func measureIconOnlyWidth(density: ?ControlDensity): Float32 {
    let ctx = UiContext(Renderer.headless(), Theme.light())
    let box = MeasureBox()
    let run = {=>
        box.measured = IconButton(IconName.Save, onClick: {=> ()})
            .measure(ctx, Size(300.0, 200.0))
    }
    match (density) {
        case Some(value) => ctx.withKitScope(KitContext(density: value), run)
        case None => run()
    }
    box.measured.w
}

@Test
func aTouchScopeGrowsTheButtonHitTargetToFortyFour(): Unit {
    // Before the fix this measured 38: the theme recipe, with the scope ignored.
    @Expect(measureButton(Some(ControlDensity.Touch)), Float32(44.0))
}

@Test
func aCompactScopeShrinksTheButtonHitTargetToThirtyTwo(): Unit {
    @Expect(measureButton(Some(ControlDensity.Compact)), Float32(32.0))
}

@Test
func anUnscopedButtonKeepsTheThemeRecipe(): Unit {
    // The regression guard: code that never heard of KitScope must behave exactly as before.
    @Expect(measureButton(None), Float32(38.0))
    @Expect(kitDensityName(testContext().kit().density), "comfortable")
}

@Test
func anExplicitThemeRecipeBeatsTheScopeDensity(): Unit {
    // A product that installed its own recipe outranks a scope default. The scoped button must
    // keep the explicit 52, not fall back to Touch's 44.
    let explicit = ButtonLayoutStyle(minHeight: 52.0, iconOnlySize: 52.0)
    let themed = Theme.light().withComponents(ComponentTheme(buttonLayout: explicit))
    @Expect(measureButton(Some(ControlDensity.Touch), theme: themed), Float32(52.0))
}

@Test
func aReinstalledDefaultRecipeIsIndistinguishableFromNoRecipe(): Unit {
    // The documented limitation, pinned so it cannot drift silently: `ComponentTheme.buttonLayout`
    // is not optional, so "the product re-installed the built-in recipe" and "the product set
    // nothing" are the same value and cannot be told apart. Both therefore yield to the scope.
    //
    // Either answer is defensible and they differ only in intent, not in geometry — installing
    // `ButtonLayoutStyle()` is installing the 38 recipe, and a Touch scope would give 44. This
    // asserts the behaviour we actually ship rather than the one the doc comment would prefer.
    let reinstalled = Theme.light().withComponents(ComponentTheme(buttonLayout: ButtonLayoutStyle()))
    @Expect(measureButton(Some(ControlDensity.Touch), theme: reinstalled), Float32(44.0))
    // And with no scope it is the plain 38, same as a theme that never mentioned the field.
    @Expect(measureButton(None, theme: reinstalled), Float32(38.0))
}

@Test
func siblingScopesDoNotLeakDensity(): Unit {
    // Scope isolation was proven for the value in the KitContext packet; this proves it reaches
    // the geometry, which is what a user sees.
    @Expect(measureButton(Some(ControlDensity.Touch)), Float32(44.0))
    @Expect(measureButton(Some(ControlDensity.Compact)), Float32(32.0))
    // Back to unscoped: the previous scopes must not have left anything behind.
    @Expect(measureButton(None), Float32(38.0))
}

@Test
func theDensityRecipeAgreesWithItsOwnHitTarget(): Unit {
    // Two hard-coded numbers describe each density: `minimumHitTarget()` and `buttonLayout()`.
    // Nothing read both before, so they could drift silently. Wiring density into controls makes
    // them the same decision, and this pins that they agree.
    for (density in [ControlDensity.Compact, ControlDensity.Comfortable,
                     ControlDensity.Touch]) {
        @Expect(density.buttonLayout().minHeight, density.minimumHitTarget())
        @Expect(density.buttonLayout().iconOnlySize, density.minimumHitTarget())
    }
}

@Test
func anIconOnlyButtonFollowsTheScopeDensityToo(): Unit {
    // `IconButton` derives an icon-only button's width from `iconOnlySize`, a different field of
    // the same recipe than the `minHeight` the title buttons use. A fix that only rewired
    // `minHeight` would leave icon buttons at the theme size forever, so this measures width.
    @Expect(measureIconOnlyWidth(Some(ControlDensity.Touch)), Float32(44.0))
    @Expect(measureIconOnlyWidth(Some(ControlDensity.Compact)), Float32(32.0))
    // Unscoped, the theme recipe applies again — the regression guard for the icon path.
    @Expect(measureIconOnlyWidth(None), Float32(38.0))
}
