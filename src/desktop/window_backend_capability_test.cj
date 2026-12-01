package chui.desktop

/*
 * The capability checks exist to keep a backend limitation from being reported as a framework
 * failure, and — more importantly — to keep a real failure from being hidden behind one. Both
 * directions need cover, so every case below is paired: one input that must skip, one that must
 * not.
 */

@Test
func fullscreenOnlyVideoDriverNamesOnlyKmsdrm(): Unit {
    @Expect(fullscreenOnlyVideoDriver("kmsdrm"), true)
    // Backends that can host a windowed, resizable window must never be classified as
    // fullscreen-only, or a genuine resize defect on them would be silently skipped.
    for (driver in ["cocoa", "x11", "wayland", "windows", "dummy", "offscreen", ""]) {
        @Expect(fullscreenOnlyVideoDriver(driver), false)
    }
}

@Test
func classifyWindowedResizeReportsSupportedWhenTheSizeTook(): Unit {
    @Expect(classifyWindowedResize(240, 160, 240, 160, "cocoa"),
        WindowedResizeSupport.Supported)
    // A fullscreen backend that somehow honoured the request is still Supported: the observation
    // wins over the name list.
    @Expect(classifyWindowedResize(240, 160, 240, 160, "kmsdrm"),
        WindowedResizeSupport.Supported)
}

@Test
func classifyWindowedResizeBlamesTheBackendOnlyOnAKnownFullscreenDriver(): Unit {
    @Expect(classifyWindowedResize(240, 160, 1024, 768, "kmsdrm"),
        WindowedResizeSupport.Unsupported)
    // Same observation on a backend that should be able to do it is Unknown, not Unsupported:
    // calling it a capability gap would excuse what may be a real defect.
    @Expect(classifyWindowedResize(240, 160, 1024, 768, "cocoa"),
        WindowedResizeSupport.Unknown)
}

@Test
func classifyWindowedResizeRejectsNonPositiveRequests(): Unit {
    @Expect(classifyWindowedResize(0, 160, 0, 160, "cocoa"), WindowedResizeSupport.Unknown)
    @Expect(classifyWindowedResize(240, -1, 240, -1, "kmsdrm"), WindowedResizeSupport.Unknown)
}

@Test
func windowedResizeSkipReasonSkipsOnlyTheFullscreenBackend(): Unit {
    let skipped = windowedResizeSkipReason(240, 160, 1024, 768, "kmsdrm")
    @Expect(skipped.isSome())
    match (skipped) {
        case Some(reason) =>
            // The reason has to be legible alone in a log: backend name and both sizes.
            @Expect(reason.contains("kmsdrm"))
            @Expect(reason.contains("240x160"))
            @Expect(reason.contains("1024x768"))
            @Expect(reason.startsWith("skipped:"))
        case None => @Expect(false)
    }
    // Applied size: nothing to skip on any backend.
    @Expect(windowedResizeSkipReason(240, 160, 240, 160, "kmsdrm").isNone())
    // Not applied on a capable backend: must stay None so the assertion fails loudly.
    @Expect(windowedResizeSkipReason(240, 160, 1024, 768, "cocoa").isNone())
}

@Test
func declaredWindowSizeSkipReasonUsesAskedVersusMeasured(): Unit {
    @Expect(declaredWindowSizeSkipReason(240, 120, 240, 120, "cocoa").isNone())
    @Expect(declaredWindowSizeSkipReason(240, 120, 240, 120, "kmsdrm").isNone())
    let substituted = declaredWindowSizeSkipReason(240, 120, 1024, 768, "kmsdrm")
    @Expect(substituted.isSome())
    match (substituted) {
        case Some(reason) =>
            @Expect(reason.contains("kmsdrm"))
            @Expect(reason.contains("240x120"))
            @Expect(reason.contains("1024x768"))
        case None => @Expect(false)
    }
    // A capable backend that substituted a size is a failure, not a skip.
    @Expect(declaredWindowSizeSkipReason(240, 120, 1024, 768, "cocoa").isNone())
    // An unknown ask is not a reason to skip; the caller had nothing to assert against.
    @Expect(declaredWindowSizeSkipReason(0, 0, 1024, 768, "kmsdrm").isNone())
}

@Test
func windowedResizeSupportComparesByState(): Unit {
    @Expect(WindowedResizeSupport.Supported == WindowedResizeSupport.Supported)
    @Expect(!(WindowedResizeSupport.Supported == WindowedResizeSupport.Unsupported))
    @Expect(WindowedResizeSupport.Unknown != WindowedResizeSupport.Unsupported)
    @Expect(!(WindowedResizeSupport.Unsupported != WindowedResizeSupport.Unsupported))
}
