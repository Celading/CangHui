package chui.symbol

import sdl.{Color, Rect, Renderer}

private class SymbolTestProvider <: SymbolProvider {
    private let providerId: String
    private let symbolName: String

    init(providerId: String, symbolName: String) {
        this.providerId = providerId
        this.symbolName = symbolName
    }

    public func id(): String { providerId }
    public func source(): SymbolProviderSource {
        SymbolProviderSource("https://example.invalid/symbols", "test-revision", "test", "MIT", "symbols")
    }
    public func descriptors(): Array<SymbolDescriptor> {
        [SymbolDescriptor(symbolName, variants: [SymbolVariant.Outlined], sourcePath: "symbols/${symbolName}.svg")]
    }
    public func resolve(name: String, _: SymbolVariant): ?SymbolGlyph {
        if (name != symbolName) { return None }
        Some(SymbolGlyph(providerId, name, "symbols/${name}.svg") {_, _, _ => ()})
    }
}

private class DuplicateSymbolTestProvider <: SymbolProvider {
    public func id(): String { "duplicate" }
    public func source(): SymbolProviderSource {
        SymbolProviderSource("https://example.invalid/duplicate", "test-revision", "test", "MIT", "symbols")
    }
    public func descriptors(): Array<SymbolDescriptor> {
        [SymbolDescriptor("same"), SymbolDescriptor("same")]
    }
    public func resolve(_: String, _: SymbolVariant): ?SymbolGlyph { None }
}

private class GlobalAliasTestAdapter <: SymbolAdapter {
    private let idValue: String
    private let aliasValue: String
    private let targetValue: String

    init(idValue: String, aliasValue: String, targetValue: String) {
        this.idValue = idValue
        this.aliasValue = aliasValue
        this.targetValue = targetValue
    }

    public func providerId(): String { idValue }
    public func canonicalName(name: String): ?String {
        if (name == targetValue) { Some(targetValue) } else { None }
    }
    public func globalAliases(): Array<SymbolAlias> {
        [SymbolAlias(aliasValue, SymbolName(targetValue, provider: idValue))]
    }
}

@Test
func builtInProviderKeepsLegacyIconNamesAndAliases(): Unit {
    let registry = SymbolRegistry()
    let direct = registry.resolve(SymbolName("save", provider: "builtin"))
    @Expect(direct.resolved.qualified(), "builtin.save")
    let alias = registry.resolve(SymbolName("delete", provider: "builtin"))
    @Expect(alias.resolved.qualified(), "builtin.trash")
}

@Test
func missingSymbolsFallbackOrFailDeterministically(): Unit {
    let registry = SymbolRegistry()
    let fallback = registry.resolve(SymbolName("not-present", provider: "material"))
    @Expect(fallback.fallback)
    @Expect(fallback.resolved.qualified(), "builtin.missing")
    try {
        let _ = registry.resolve(SymbolName("not-present", provider: "material"),
            policy: SymbolMissingPolicy.Strict)
        @Fail("Strict Symbol lookup should reject a missing provider entry.")
    } catch (_: IllegalArgumentException) {
        @Expect(true)
    }
}

@Test
func providerAndAliasDuplicatesAreRejected(): Unit {
    let registry = SymbolRegistry(includeBuiltin: false)
    try {
        registry.register(DuplicateSymbolTestProvider())
        @Fail("Duplicate canonical Symbol names should fail registration.")
    } catch (_: IllegalStateException) {
        @Expect(true)
    }
    registry.register(SymbolTestProvider("one", "add"), GlobalAliasTestAdapter("one", "create", "add"))
    try {
        registry.register(SymbolTestProvider("two", "plus"), GlobalAliasTestAdapter("two", "create", "plus"))
        @Fail("Cross-provider global aliases should fail registration.")
    } catch (_: IllegalStateException) {
        @Expect(true)
    }
}

@Test
func symbolDrawIrCarriesStyleDirectionAccessibilityAndFallback(): Unit {
    let renderer = Renderer.recordingHeadless()
    let _ = drawSymbol(renderer, SymbolName("chevron-left", provider: "builtin"),
        Rect(2.0, 3.0, 24.0, 24.0), Color.rgb(10, 20, 30), weight: 600.0,
        variant: SymbolVariant.Filled, direction: SymbolDirection.RightToLeft,
        accessibilityLabel: "Previous")
    let commands = renderer.drawIr()
    @Expect(commands[0].kind, "symbol")
    let json = commands[0].toJson()
    @Expect(json.contains("\"provider\":\"builtin\""))
    @Expect(json.contains("\"mirrored\":true"))
    @Expect(json.contains("\"accessibilityLabel\":\"Previous\""))
    @Expect(json.contains("\"variantFallback\":true"))
}

private class FontGlyphTestProvider <: SymbolProvider {
    public func id(): String { "hmfont" }
    public func source(): SymbolProviderSource {
        SymbolProviderSource("https://example.invalid/hm-symbol", "test-revision", "test", "MIT", "symbols")
    }
    public func descriptors(): Array<SymbolDescriptor> {
        [SymbolDescriptor("house", variants: [SymbolVariant.Outlined], sourcePath: "HMSymbolVF.ttf")]
    }
    public func resolve(name: String, _: SymbolVariant): ?SymbolGlyph {
        if (name != "house") { return None }
        Some(SymbolGlyph.fontGlyph("hmfont", name, "HMSymbolVF.ttf",
            family: "HM Symbol", codePoint: 0xE001, weight: 400.0))
    }
}

@Test
func aFontGlyphDeclaresItsFamilyCodePointAndSource(): Unit {
    // A font-based Symbol must not go through a vector painter: the host has to load
    // the family itself, and it can only do that if the glyph states which family and
    // which code point it actually is.
    let glyph = SymbolGlyph.fontGlyph("hmfont", "house", "HMSymbolVF.ttf",
        family: "HM Symbol", codePoint: 0xE001, weight: 400.0)
    @Expect(glyph.provider, "hmfont")
    @Expect(glyph.name, "house")
    @Expect(glyph.isFontGlyph())
    @Expect(glyph.fontFamily(), "HM Symbol")
    @Expect(glyph.fontCodePoint(), 0xE001)
    @Expect(glyph.fontWeight(), 400.0)
}

@Test
func aSupplementaryPrivateUseCodePointIsAccepted(): Unit {
    // The real HM Symbol catalog lives above U+FFFF. Rejecting those code points would
    // make the contract unusable for the very font it exists for.
    let glyph = SymbolGlyph.fontGlyph("hmsymbol", "star", "HMSymbolVF.ttf",
        family: "HM Symbol", codePoint: 0xF004B, weight: 400.0)
    @Expect(glyph.isFontGlyph())
    @Expect(glyph.fontCodePoint(), 0xF004B)
}

@Test
func aVectorGlyphIsNotMistakenForAFontGlyph(): Unit {
    // The existing vector path must keep reporting itself honestly, otherwise a host
    // would try to resolve a font that does not exist.
    let glyph = SymbolGlyph("builtin", "save", "sdl/src/icon_draw.cj") {_, _, _ => ()}
    @Expect(!glyph.isFontGlyph())
    @Expect(glyph.fontFamily(), "")
    @Expect(glyph.fontCodePoint(), 0)
}

@Test
func aFontGlyphReachesDrawIrWithItsFontFacts(): Unit {
    // The presenter reads Draw IR, not the registry. If the family and code point do
    // not reach the recording, iOS still cannot draw a font-based symbol.
    let renderer = Renderer.recordingHeadless()
    let _ = SymbolsWithFontGlyph.draw(renderer, SymbolName("house", provider: "hmfont"),
        Rect(4.0, 5.0, 24.0, 24.0), Color.rgb(1, 2, 3))
    let commands = renderer.drawIr()
    @Expect(commands[0].kind, "symbol")
    let json = commands[0].toJson()
    @Expect(json.contains("\"symbolKind\":\"font-glyph\""))
    @Expect(json.contains("\"fontFamily\":\"HM Symbol\""))
    @Expect(json.contains("\"fontCodePoint\":57345"))
}

private class SymbolsWithFontGlyph {
    static func draw(renderer: Renderer, requested: SymbolName, rect: Rect, color: Color): Unit {
        let registry = SymbolRegistry(includeBuiltin: false)
        registry.register(FontGlyphTestProvider())
        let resolution = registry.resolve(requested)
        renderer.symbolIr(
            resolution.resolved.provider,
            resolution.resolved.name,
            rect,
            color,
            symbolKind: if (resolution.glyph.isFontGlyph()) { "font-glyph" } else { "vector" },
            fontFamily: resolution.glyph.fontFamily(),
            fontCodePoint: resolution.glyph.fontCodePoint(),
            fontWeight: resolution.glyph.fontWeight())
    }
}
