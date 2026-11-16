package chui.graphics

import sdl.Renderer

private func conformanceCapabilities(): GraphicsAdapterCapabilities {
    GraphicsAdapterCapabilities(
        "test-provider",
        "test-adapter",
        GraphicsBackend.Software,
        GraphicsProfile.Core3D,
        GraphicsLimits(4096, 4, 8, 4),
        capabilities: [
            GraphicsCapability.RenderPipeline,
            GraphicsCapability.SampledTexture,
            GraphicsCapability.DepthTexture
        ])
}

private func conformanceLease(generation: Int64): GraphicsSurfaceLease {
    GraphicsSurfaceLease("conformance-surface", "opaque-token", 800.0, 600.0, 1600, 1200, 2.0, generation)
}

/** An adapter that never refuses anything: the kit must catch it. */
private class SloppyGraphicsAdapter <: GraphicsAdapter {
    public func capabilities(): GraphicsAdapterCapabilities { conformanceCapabilities() }

    public func select(
        request: GraphicsAdapterRequest,
        surface: GraphicsSurfaceLease
    ): GraphicsAdapterSelection {
        GraphicsAdapterSelection(
            GraphicsAdapterSelectionStatus.Selected, "always", request, capabilities(), surface,
            detail: "accepts everything")
    }

    public func release(releasedSurfaceId: String, releasedGeneration: Int64): GraphicsAdapterReceipt {
        GraphicsAdapterReceipt(true, "release", "always", releasedSurfaceId, releasedGeneration)
    }
}

@Test
func fakeAdapterPassesAdapterConformance(): Unit {
    let adapter = FakeGraphicsAdapter(conformanceCapabilities())
    let report = runGraphicsAdapterConformance(adapter, conformanceLease(7))
    @Expect(report.passed(), true)
    @Expect(report.failureCount(), 0)
    @Expect(report.checkCount() >= 8, true)
    @Expect(report.toJson().contains("canghui.graphics-adapter-conformance.v0"), true)
}

@Test
func sdlAdapterPassesAdapterConformance(): Unit {
    let adapter = SdlGraphicsAdapter(Renderer.headless(), GraphicsLimits(4096, 4, 8, 4))
    let report = runGraphicsAdapterConformance(adapter, conformanceLease(3))
    @Expect(report.passed(), true)
    @Expect(report.providerId, "sdl3")
    @Expect(report.adapterId, "headless")
    @Expect(adapter.isSelected(), true)
}

@Test
func conformanceFailsAnAdapterThatNeverRefuses(): Unit {
    let report = runGraphicsAdapterConformance(SloppyGraphicsAdapter(), conformanceLease(5))
    @Expect(report.passed(), false)
    @Expect(report.failureCount() > 0, true)
    var sawReleaseBeforeSelect = false
    for (index in 0..report.checkCount()) {
        let check = report.checkAt(index)
        if (check.name == "release-before-select" && !check.ok) { sawReleaseBeforeSelect = true }
    }
    @Expect(sawReleaseBeforeSelect, true)
}

@Test
func sdlBackendNamesMapToPortableBackends(): Unit {
    @Expect(graphicsBackendName(sdlGraphicsBackend("metal")), "metal")
    @Expect(graphicsBackendName(sdlGraphicsBackend("direct3d12")), "d3d12")
    @Expect(graphicsBackendName(sdlGraphicsBackend("opengles2")), "opengles")
    @Expect(graphicsBackendName(sdlGraphicsBackend("headless")), "software")
    @Expect(graphicsBackendName(sdlGraphicsBackend("something-new")), "software")
}

@Test
func sdlAdapterRefusesOversizedSurface(): Unit {
    let adapter = SdlGraphicsAdapter(Renderer.headless(), GraphicsLimits(1024, 4, 8, 4))
    let oversized = GraphicsSurfaceLease("big", "token", 2048.0, 2048.0, 4096, 4096, 2.0, 1)
    let selection = adapter.select(GraphicsAdapterRequest(GraphicsProfile.Core3D), oversized)
    @Expect(selection.status == GraphicsAdapterSelectionStatus.Unsupported, true)
    @Expect(selection.code, "surface-too-large")
    @Expect(adapter.isSelected(), false)
}
