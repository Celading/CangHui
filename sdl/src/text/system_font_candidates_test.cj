package sdl.text

@Test
func systemFontCandidatesPreferInstalledHarmonyAndCjkMacFaces(): Unit {
    let candidates = systemFontCandidatesFor("/fixtures/example")

    @Expect(candidates[0], "/fixtures/example/Library/Fonts/HarmonyOS_Sans_SC.ttf")
    @Expect(candidates[1], "/fixtures/example/Library/Fonts/HarmonyOS Sans SC.ttf")
    @Expect(candidates[7], "/System/Library/Fonts/Hiragino Sans GB.ttc")
    @Expect(candidates[10], "/System/Library/Fonts/SFNS.ttf")
    // HarmonyOS exposes no macOS/Linux font tree: its faces must be in the chain.
    @Expect(candidates.contains("/system/fonts/HarmonyOS_Sans_SC.ttf"), true)
    @Expect(candidates.contains("/system/fonts/HarmonyOS_Sans.ttf"), true)
    @Expect(candidates.contains("/system/fonts/HYQiHeiL3.ttf"), true)
}

@Test
func systemFontCandidatesCoverRhelAndOpenEulerFlatLayout(): Unit {
    let candidates = systemFontCandidatesFor("/fixtures/example")

    // Fedora, RHEL and openEuler place fonts in flat per-family directories rather than the
    // Debian/Ubuntu `truetype/<family>` / `opentype/<family>` trees. A stock openEuler host
    // reports 218 fonts through fontconfig and still failed text-backend init while only the
    // Debian paths were listed, so these have to stay in the chain.
    @Expect(candidates.contains("/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc"), true)
    @Expect(candidates.contains("/usr/share/fonts/dejavu/DejaVuSans.ttf"), true)
    @Expect(candidates.contains("/usr/share/fonts/liberation/LiberationSans-Regular.ttf"), true)
    @Expect(candidates.contains("/usr/share/fonts/google-noto/NotoSans-Regular.ttf"), true)

    // The Debian/Ubuntu paths stay, because dropping them would regress the distros they serve.
    @Expect(candidates.contains("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"), true)

    // CJK-capable faces must still come before the Latin-only fallbacks, or Chinese text loses
    // glyphs on any distro once a Latin face opens first.
    let cjk = candidates.index("/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc")
    let latinOnly = candidates.index("/usr/share/fonts/dejavu/DejaVuSans.ttf")
    match ((cjk, latinOnly)) {
        case (Some(cjkAt), Some(latinAt)) => @Expect(cjkAt < latinAt)
        case _ => @Expect(false)
    }
}

@Test
func startupFontCandidatesRetainSystemPriorityAndApplicationOrder(): Unit {
    let candidates = startupFontCandidates(["system.ttf", "cjk.ttc"], ["brand.ttf", "bundle.ttf"])
    @Expect(candidates.size, 4)
    @Expect(candidates[0], "system.ttf")
    @Expect(candidates[1], "cjk.ttc")
    @Expect(candidates[2], "brand.ttf")
    @Expect(candidates[3], "bundle.ttf")
}

@Test
func startupFontCandidatesAcceptPackagedFacesWithoutSystemFonts(): Unit {
    let candidates = startupFontCandidates([], ["/bundle/assets/font.ttf"])
    @Expect(candidates.size, 1)
    @Expect(candidates[0], "/bundle/assets/font.ttf")
    @Expect(startupFontCandidates([], []).isEmpty())
}

@Test
func startupFontCandidatesRejectEmptyAndNulPathsAndPreserveSpaces(): Unit {
    let candidates = startupFontCandidates(["system.ttf"],
        ["", "system.ttf", "bad\u{0}.ttf", "font with spaces.ttf", "font with spaces.ttf"])
    @Expect(candidates.size, 2)
    @Expect(candidates[0], "system.ttf")
    @Expect(candidates[1], "font with spaces.ttf")
}
