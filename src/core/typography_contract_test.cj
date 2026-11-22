package chui.core

/*
 * T1–T4 acceptance: a measurement says where it came from, and a line-height policy says what it
 * could not deliver.
 *
 * The constraint behind every test here: `Renderer` reports width and height only, so a real
 * ascent does not exist inside this process. The contract therefore degrades `Natural` and labels
 * the degradation rather than inventing a vertical metric.
 */

private func estimate(width: Float32, height: Float32): TextMetrics {
    TextMetrics(width: width, height: height)
}

private func measured(width: Float32, height: Float32, ascent!: Float32, descent!: Float32): TextMetrics {
    TextMetrics(width: width, height: height, ascent: ascent, descent: descent,
        source: TextMetricSource.Provider)
}

@Test
func estimateIsMarkedAsEstimate(): Unit {
    let metrics = estimate(40.0, 20.0)
    @Expect(metrics.source == TextMetricSource.Estimated)
    @Expect(!metrics.hasVerticalMetrics())
    @Expect(metrics.describe().contains("source=estimated"))
    // The absence is named, not defaulted to a plausible fraction of the height.
    @Expect(metrics.describe().contains("ascent=unverified"))
}

@Test
func providerMetricsCarryTheirVerticalExtent(): Unit {
    let metrics = measured(40.0, 16.0, ascent: 12.0, descent: 4.0)
    @Expect(metrics.source == TextMetricSource.Provider)
    @Expect(metrics.hasVerticalMetrics())
    @Expect(metrics.describe().contains("source=provider"))
    @Expect(metrics.describe().contains("ascent=present"))
}

@Test
func naturalDegradesAndSaysSoWhenMetricsAreEstimated(): Unit {
    // The central honesty check: the caller asked for a natural box and the environment cannot
    // build one. Returning the height silently would look like a rounding difference.
    let result = resolveLineHeight(TextLineHeight.Natural, estimate(40.0, 20.0))
    @Expect(result.lineHeight, 20.0)
    @Expect(!result.clipped)
    @Expect(result.degradedFrom.isSome())
    @Expect(result.degradedFrom.getOrThrow() == TextLineHeight.Natural)
    @Expect(result.describe().contains("degraded_from=natural"))
}

@Test
func naturalUsesTheRealExtentWhenItHasOne(): Unit {
    let result = resolveLineHeight(TextLineHeight.Natural, measured(40.0, 16.0, ascent: 12.0, descent: 4.0))
    @Expect(result.lineHeight, 16.0)
    @Expect(result.degradedFrom.isNone())
    @Expect(result.describe().contains("degraded_from=none"))
    // A font whose extent exceeds its reported height must not be squeezed.
    let tall = resolveLineHeight(TextLineHeight.Natural, measured(40.0, 10.0, ascent: 12.0, descent: 4.0))
    @Expect(tall.lineHeight, 16.0)
}

@Test
func minimumPolicyNeverClipsTheInk(): Unit {
    // A lower bound that clips is not a lower bound.
    let result = resolveLineHeight(TextLineHeight.Minimum(8.0), estimate(40.0, 20.0))
    @Expect(result.lineHeight, 20.0)
    @Expect(!result.clipped)
    // Asking for more than the content needs is honoured.
    let roomy = resolveLineHeight(TextLineHeight.Minimum(30.0), estimate(40.0, 20.0))
    @Expect(roomy.lineHeight, 30.0)
    @Expect(!roomy.clipped)
}

@Test
func exactPolicyReportsClippingInsteadOfHidingIt(): Unit {
    let result = resolveLineHeight(TextLineHeight.Exact(10.0), estimate(40.0, 20.0))
    @Expect(result.lineHeight, 10.0)
    @Expect(result.clipped)
    @Expect(result.describe().contains("clipped=yes"))
    // A generous exact height is not clipping.
    let fits = resolveLineHeight(TextLineHeight.Exact(30.0), estimate(40.0, 20.0))
    @Expect(!fits.clipped)
    @Expect(fits.describe().contains("clipped=no"))
}

@Test
func unsupportedFontFeaturesAreReportedNotIgnored(): Unit {
    // The renderer has no OpenType feature switches. Asking for tabular figures and getting
    // proportional ones silently is how a table of numbers stops lining up in production.
    let set = FontFeatureSet(features: [FontFeature.TabularFigures, FontFeature.Kerning])
    @Expect(set.count(), 2)
    @Expect(set.status(FontFeature.TabularFigures) == FontFeatureStatus.Unsupported)
    @Expect(set.status(FontFeature.Kerning) == FontFeatureStatus.Unsupported)
    @Expect(!set.allEnabled())
    @Expect(set.describe().contains("tabular_figures:unsupported"))
    @Expect(set.describe().contains("kerning:unsupported"))
}

@Test
func unrequestedFeatureIsStillReportedUnsupported(): Unit {
    // The answer to "may I rely on tabular figures here" does not depend on having asked.
    let empty = FontFeatureSet()
    @Expect(empty.count(), 0)
    @Expect(empty.status(FontFeature.SmallCaps) == FontFeatureStatus.Unsupported)
    @Expect(empty.describe(), "features=none")
    // An empty set has nothing to fail, so it reports no false claim either way.
    @Expect(empty.allEnabled())
}

@Test
func duplicateFeatureIsRecordedOnce(): Unit {
    let set = FontFeatureSet(features: [FontFeature.Kerning, FontFeature.Kerning])
    @Expect(set.count(), 1)
}

@Test
func verticalWritingIsRefusedRatherThanLaidOutSideways(): Unit {
    @Expect(writingModeStatus(WritingMode.HorizontalTb) == FontFeatureStatus.Enabled)
    @Expect(writingModeStatus(WritingMode.VerticalRl) == FontFeatureStatus.Unsupported)
}

@Test
func everyFeatureHasAStableDistinctName(): Unit {
    @Expect(FONT_FEATURE_ALL.size, 6)
    var seen: Int64 = 0
    let names = StringBuilder()
    for (feature in FONT_FEATURE_ALL) {
        let bit = Int64(1) << feature.code()
        @Expect((seen & bit) == 0)
        seen = seen | bit
        let name = fontFeatureName(feature)
        @Expect(!names.toString().contains("|" + name + "|"))
        names.append("|")
        names.append(name)
        names.append("|")
    }
}

@Test
func lineHeightPoliciesAreDistinguishable(): Unit {
    // Equality must not conflate Natural with a numeric policy, or a degraded result would look
    // like an undegraded one.
    @Expect(TextLineHeight.Natural == TextLineHeight.Natural)
    @Expect(!(TextLineHeight.Natural == TextLineHeight.Minimum(20.0)))
    @Expect(TextLineHeight.Minimum(20.0) == TextLineHeight.Minimum(20.0))
    @Expect(!(TextLineHeight.Minimum(20.0) == TextLineHeight.Exact(20.0)))
    @Expect(TextLineHeight.Natural.label(), "natural")
    @Expect(TextLineHeight.Exact(10.0).label(), "exact")
}
