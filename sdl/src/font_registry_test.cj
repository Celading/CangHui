package sdl

import std.fs.exists

protected func bundledFontFixture(): String {
    for (candidate in bundledFontCandidatesFor("")) {
        if (exists(candidate)) { return candidate }
    }
    ""
}

@Test
func bundledFontCandidatesPreferExplicitEnvironmentPath(): Unit {
    let candidates = bundledFontCandidatesFor("/opt/app/HarmonyOS_Sans_SC.ttf")
    @Expect(candidates[0], "/opt/app/HarmonyOS_Sans_SC.ttf")
    @Expect(candidates[1], "assets/fonts/HarmonyOS_Sans_SC.ttf")
}

@Test
func registeredFontFacesListOnlyExistingApplicationFaces(): Unit {
    // A host that paints with its own font stack cannot see this registry, so it needs
    // the declared family/path pairs. A face whose file is gone must not be declared:
    // the host would resolve a name it can never open and draw nothing.
    let bundled = bundledFontFixture()
    @Expect(!bundled.isEmpty())
    Fonts.clear()
    Fonts.clearApplicationFamily()
    try {
        @Expect(registeredFontFaces().size, 0)
        Fonts.register("zeta-face", bundled)
        Fonts.register("alpha-face", bundled)
        Fonts.register("missing-face", "/nonexistent/CangHui-Missing.ttf")
        let faces = registeredFontFaces()
        @Expect(faces.size, 2)
        @Expect(faces[0].family, "alpha-face")
        @Expect(faces[1].family, "zeta-face")
        @Expect(faces[0].path, bundled)
        @Expect(faces[0].sourceName(), "application")
    } finally {
        Fonts.clear()
        Fonts.clearApplicationFamily()
        Fonts.clearBundledFallbackOverride()
    }
}

@Test
func fontResolutionOrdersExplicitThemeApplicationBundledSystem(): Unit {
    let bundled = bundledFontFixture()
    @Expect(!bundled.isEmpty())
    Fonts.clear()
    Fonts.clearApplicationFamily()
    Fonts.registerBundledFallback(bundled)
    Fonts.register("component-face", bundled)
    Fonts.register("theme-face", bundled)
    Fonts.register("application-face", bundled)
    Fonts.useApplicationFamily("application-face")
    try {
        let explicit = Fonts.resolutionChain(
            explicitFamily: Some("component-face"), themeFamily: Some("theme-face"))
        @Expect(explicit[0].sourceName(), "application")
        @Expect(explicit[0].family, "component-face")

        let themed = Fonts.resolutionChain(themeFamily: Some("theme-face"))
        @Expect(themed[0].sourceName(), "theme")
        @Expect(themed[0].family, "theme-face")

        let application = Fonts.resolutionChain()
        @Expect(application[0].sourceName(), "application")
        @Expect(application[0].family, "application-face")

        Fonts.clearApplicationFamily()
        let fallback = Fonts.resolutionChain()
        @Expect(fallback[0].sourceName(), "bundled")
        @Expect(fallback[0].family, CANGHUI_DEFAULT_FONT_FAMILY)
        @Expect(fallback[fallback.size - 1].sourceName(), "system")
    } finally {
        Fonts.clear()
        Fonts.clearApplicationFamily()
        Fonts.clearBundledFallbackOverride()
    }
}
