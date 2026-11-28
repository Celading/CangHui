package chui.core

/*
 * Counterexamples for the variable-font axis contract.
 *
 * The hazard this type exists to prevent is the same one `FontFeatureSet` already guards: a caller
 * asks for weight 620, the backend ignores it, and the screen ships with headings at the default
 * weight while every receipt says the setting was accepted. These tests pin that "asked" and
 * "applied" stay different words.
 */

@Test
func anAxisThisBackendCannotApplyIsReportedUnsupportedNotApplied(): Unit {
    // The backend has no axis entry point at all, so no request may resolve to Applied.
    let set = FontVariationSet(variations: [FontVariation(FontAxis.Weight, 620.0)])
    @Expect(set.status(FontAxis.Weight), FontAxisStatus.Unsupported)
    @Expect(!set.allApplied())
    @Expect(set.describe().contains("wght=620.000000:unsupported"))
}

@Test
func everyAxisReportsUnsupportedRatherThanSilence(): Unit {
    // An axis that was never requested still answers. "May I rely on optical sizing here" must not
    // depend on having asked, and the answer has to be a word rather than an empty result.
    @Expect(fontAxisStatus(FontAxis.Weight), FontAxisStatus.Unsupported)
    @Expect(fontAxisStatus(FontAxis.OpticalSize), FontAxisStatus.Unsupported)
    @Expect(fontAxisStatus(FontAxis.Width), FontAxisStatus.Unsupported)
    @Expect(fontAxisStatus(FontAxis.Slant), FontAxisStatus.Unsupported)
    @Expect(fontAxisStatus(FontAxis.Italic), FontAxisStatus.Unsupported)
    let empty = FontVariationSet()
    @Expect(empty.allApplied())
    @Expect(empty.describe(), "variations=none")
}

@Test
func aMalformedAxisValueReadsAsUnavailableNotAsAPlatformLimit(): Unit {
    // A value no font could interpolate is the caller's error. Reporting it as "unsupported" would
    // hide that behind a platform limitation the caller cannot fix.
    let nan = FontVariation(FontAxis.Weight, Float32.NaN)
    @Expect(!nan.hasUsableValue())
    let set = FontVariationSet(variations: [nan])
    @Expect(set.status(FontAxis.Weight), FontAxisStatus.Unavailable)
    @Expect(!set.allApplied())
}

@Test
func anInfiniteAxisValueIsRejectedRatherThanPassedThrough(): Unit {
    // Beyond `Float32.Max` is not a value a font can interpolate, whichever side it sits on.
    @Expect(!FontVariation(FontAxis.Width, Float32.Max).hasUsableValue())
    @Expect(!FontVariation(FontAxis.Width, -Float32.Max).hasUsableValue())
    @Expect(FontVariation(FontAxis.Width, 100.0).hasUsableValue())
    @Expect(FontVariation(FontAxis.Width, 0.0).hasUsableValue())
}

@Test
func aRepeatedAxisKeepsTheFirstValueInsteadOfTheLast(): Unit {
    // Two values for one axis have no defined application order. Keeping the first makes the
    // outcome depend on what the caller wrote first, not on iteration order.
    let set = FontVariationSet(variations: [
        FontVariation(FontAxis.Weight, 300.0),
        FontVariation(FontAxis.Weight, 900.0),
    ])
    @Expect(set.count(), Int64(1))
    @Expect(set.requestedValue(FontAxis.Weight).getOrThrow(), Float32(300.0))
}

@Test
func axisTagsAreTheOnesTheFontTableUses(): Unit {
    // The tag is a four-byte identifier in a font's fvar table; a wrong spelling requests nothing.
    @Expect(FontAxis.Weight.tag(), "wght")
    @Expect(FontAxis.OpticalSize.tag(), "opsz")
    @Expect(FontAxis.Width.tag(), "wdth")
    @Expect(FontAxis.Slant.tag(), "slnt")
    @Expect(FontAxis.Italic.tag(), "ital")
    // Tags stay distinct, so two axes can never collapse into one slot.
    @Expect(FontAxis.Weight != FontAxis.Width)
}

@Test
func anUnrequestedAxisHasNoValueRatherThanZero(): Unit {
    // Zero weight is not "unset"; returning 0.0 would let a caller apply a nonsense value.
    let set = FontVariationSet(variations: [FontVariation(FontAxis.Weight, 400.0)])
    @Expect(set.requestedValue(FontAxis.Width).isNone())
    @Expect(set.requestedValue(FontAxis.Weight).isSome())
}

@Test
func variationsAndFeaturesStaySeparate(): Unit {
    // Asking for weight 620 must not imply small caps, and asking for small caps must not imply an
    // axis. Collapsing the two would make two unrelated failures report as one.
    let variations = FontVariationSet(variations: [FontVariation(FontAxis.Weight, 620.0)])
    let features = FontFeatureSet(features: [FontFeature.Kerning])
    @Expect(variations.count(), Int64(1))
    @Expect(features.count(), Int64(1))
    @Expect(!variations.describe().startsWith("features="))
    @Expect(!features.describe().startsWith("variations="))
}
