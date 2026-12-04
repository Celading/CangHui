package chui.core

import sdl.{Color, CuiException, Rect, Renderer, Size, UiEvent}

private class MobileScenePaintProbe <: Widget {
    private let color: Color
    init(color: Color) { this.color = color; emit(this) }
    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(_: UiContext): Unit {}
    public func handle(_: UiContext, _: UiEvent): Bool { false }
}

private func sceneKey(
    theme!: String = "light",
    layout!: String = "l1",
    content!: String = "c1",
    translation!: String = "t1",
    source!: UInt64 = 1,
    width!: Float32 = 300.0,
    height!: Float32 = 200.0,
    scale!: Float32 = 1.0,
    clip!: String = "screen",
    transform!: String = "identity"
): MobileSceneCacheKey {
    MobileSceneCacheKey(
        width, height, theme: theme,
        sourceGeneration: source, lyricLayoutRevision: layout,
        lyricContentRevision: content, translationRevision: translation,
        clipIdentity: clip, transformIdentity: transform, displayScale: scale)
}

@Test
func mobileSceneCacheKeyNamesEveryInvalidationFamily(): Unit {
    let base = sceneKey()
    @Expect(base.invalidationReason(sceneKey()), "")
    @Expect(base.invalidationReason(sceneKey(theme: "dark")), "theme")
    @Expect(base.invalidationReason(sceneKey(layout: "l2")), "lyric-layout")
    @Expect(base.invalidationReason(sceneKey(content: "c2")), "lyric-content")
    @Expect(base.invalidationReason(sceneKey(translation: "t2")), "translation")
    @Expect(base.invalidationReason(sceneKey(source: 2)), "source-generation")
    @Expect(base.invalidationReason(sceneKey(width: 301.0)), "size")
    @Expect(base.invalidationReason(sceneKey(scale: 2.0)), "scale")
    @Expect(base.invalidationReason(sceneKey(clip: "row")), "clip")
    @Expect(base.invalidationReason(sceneKey(transform: "scaled")), "transform")
}

@Test
func mobileSceneCacheKeyRejectsInvalidGeometry(): Unit {
    @ExpectThrows[IllegalArgumentException](MobileSceneCacheKey(
        0.0, 100.0, theme: "light", sourceGeneration: 1,
        lyricLayoutRevision: "l", lyricContentRevision: "c",
        translationRevision: "t", clipIdentity: "screen",
        transformIdentity: "identity"))
    @ExpectThrows[IllegalArgumentException](MobileSceneCacheKey(
        100.0, 100.0, theme: "light", sourceGeneration: 1,
        lyricLayoutRevision: "l", lyricContentRevision: "c",
        translationRevision: "t", clipIdentity: "screen",
        transformIdentity: "identity", displayScale: 0.0))
}

@Test
func mobileSceneRetainedSceneReusesStaticCommandsAndAlwaysRunsDynamicSheet(): Unit {
    let runtime = MobileWidgetRuntime()
    let dynamicFrames = State<Int64>(0)
    runtime.setRetainedScene(sceneKey(),
        {=> MobileScenePaintProbe(Color.rgb(20, 30, 40))},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(20, 30, 40))},
        {ctx =>
            dynamicFrames.value += 1
            ctx.renderer.text("active ${dynamicFrames.value}", 2.0, 2.0, Color.rgb(250,250,250))
        },
        persistent: true)
    let first = runtime.renderReport(300.0, 200.0)
    @Expect(first.contains("\"status\":\"built\""))
    @Expect(dynamicFrames.value, 1)
    let second = runtime.renderReport(300.0, 200.0)
    @Expect(second.contains("\"status\":\"reused\""))
    @Expect(second.contains("\"gpuTarget\":\"unavailable\""))
    @Expect(second.contains("active 2"))
    @Expect(dynamicFrames.value, 2)
}

@Test
func mobileScenePersistentBindingReusesMatchingKeyAcrossFrames(): Unit {
    let runtime = MobileWidgetRuntime()
    let dynamicFrames = State<Int64>(0)
    runtime.setRetainedScene(sceneKey(),
        {=> Spacer()},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(20, 30, 40))},
        {ctx =>
            dynamicFrames.value += 1
            ctx.renderer.text("active ${dynamicFrames.value}", 2.0, 2.0, Color.rgb(250,250,250))
        },
        persistent: true)
    let first = runtime.renderReport(300.0, 200.0)
    let second = runtime.renderReport(300.0, 200.0)
    @Expect(first.contains("\"status\":\"built\""))
    @Expect(second.contains("\"status\":\"reused\""))
    @Expect(second.contains("active 2"))
    @Expect(dynamicFrames.value, 2)
}

@Test
func mobileScenePersistentBindingStillInvalidatesForChangedKey(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setRetainedScene(sceneKey(),
        {=> Spacer()},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(20, 30, 40))},
        {ctx => ctx.renderer.text("first", 2.0, 2.0, Color.rgb(250,250,250))},
        persistent: true)
    let _ = runtime.renderReport(300.0, 200.0)
    runtime.setRetainedScene(sceneKey(theme: "dark"),
        {=> Spacer()},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(5, 5, 5))},
        {ctx => ctx.renderer.text("second", 2.0, 2.0, Color.rgb(250,250,250))},
        persistent: true)
    let changed = runtime.renderReport(300.0, 200.0)
    @Expect(changed.contains("\"status\":\"invalidated\""))
    @Expect(changed.contains("\"invalidationReason\":\"theme\""))
    @Expect(changed.contains("second"))
    @Expect(!changed.contains("first"))
}

@Test
func mobileSceneReceiptCarriesTheKeyScaleEvenWhenLegacyPaintUsesLogicalScale(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setRetainedScene(sceneKey(scale: 2.0),
        {=> Spacer()},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(20, 30, 40))},
        {ctx => ctx.renderer.text("active", 2.0, 2.0, Color.rgb(250,250,250))},
        persistent: true)
    let report = runtime.renderReport(300.0, 200.0)
    @Expect(report.contains("\"cachedDisplayScale\":2.000000"))
}

@Test
func mobileSceneRetainedSceneReportsInvalidationAndNeverReusesStaleContent(): Unit {
    let runtime = MobileWidgetRuntime()
    let firstKey = sceneKey(content: "old lyric")
    runtime.setRetainedScene(firstKey,
        {=> Spacer()},
        {ctx => ctx.renderer.text("old static", 2.0, 2.0, Color.rgb(240,240,240))},
        {ctx => ctx.renderer.text("old dynamic", 2.0, 20.0, Color.rgb(220,220,220))})
    let _ = runtime.renderReport(300.0, 200.0)
    let nextKey = sceneKey(content: "new lyric")
    runtime.setRetainedScene(nextKey,
        {=> Spacer()},
        {ctx => ctx.renderer.text("new static", 2.0, 2.0, Color.rgb(240,240,240))},
        {ctx => ctx.renderer.text("new dynamic", 2.0, 20.0, Color.rgb(220,220,220))})
    let report = runtime.renderReport(300.0, 200.0)
    @Expect(report.contains("\"status\":\"invalidated\""))
    @Expect(report.contains("\"invalidationReason\":\"lyric-content\""))
    @Expect(report.contains("new dynamic"))
    @Expect(!report.contains("old dynamic"))
}

@Test
func mobileSceneSurfaceGenerationInvalidatesTheStaticLayer(): Unit {
    let runtime = MobileWidgetRuntime()
    runtime.setRetainedScene(sceneKey(),
        {=> Spacer()},
        {ctx => ctx.renderer.fill(Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(20,20,20))},
        {ctx => ctx.renderer.text("live", 2.0, 2.0, Color.rgb(255,255,255))})
    let _ = runtime.renderReport(300.0, 200.0)
    runtime.setSurfaceGeneration(1)
    let report = runtime.renderReport(300.0, 200.0)
    @Expect(report.contains("\"status\":\"invalidated\""))
    @Expect(report.contains("\"invalidationReason\":\"surface\""))
    @Expect(report.contains("\"surfaceGeneration\":1"))
}

@Test
func mobileSceneHeadlessStillRejectsRealTargetTextures(): Unit {
    let renderer = Renderer.recordingHeadless()
    @ExpectThrows[CuiException](renderer.createTargetTexture(100.0, 100.0))
}
