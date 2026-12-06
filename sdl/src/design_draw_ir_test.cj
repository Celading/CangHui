package sdl

@Test
func recordedOutlinePreservesGeometrySeparatelyFromStrokeThickness(): Unit {
    let renderer = Renderer.recordingHeadless()
    renderer.strokeRoundedRect(Rect(10.0, 20.0, 120.0, 80.0), 12.0, Pen(width: 3.0, color: Color.rgb(20, 30, 40)))
    let command = renderer.drawIr()[0]
    @Expect(command.data.contains("\"width\":120"))
    @Expect(command.data.contains("\"strokeWidth\":3"))
}

@Test
func recordedTextDeclaresMeasurementBackendAndOrigin(): Unit {
    let renderer = Renderer.recordingHeadless()
    renderer.text("Measured", 12.0, 14.0, Color.rgb(20, 30, 40), pointSize: 18.0)
    let command = renderer.drawIr()[0]
    @Expect(command.data.contains("\"textOrigin\":\"top-left\""))
    @Expect(command.data.contains("\"metricsBackend\":\"heuristic\""))
    @Expect(command.data.contains("\"measuredWidth\":"))
    @Expect(command.data.contains("\"measuredHeight\":"))
}

@Test
func aCenteredStringRecordsItsAnchorInsteadOfLeavingTheHostToGuess(): Unit {
    // A host that only receives top-left must re-derive centring from its own font
    // metrics, so the same glyph lands off-centre by a different amount per platform.
    // The recording has to carry the anchor and the measurement that produced it.
    let renderer = Renderer.recordingHeadless()
    renderer.textCenter("仓", Rect(100.0, 200.0, 40.0, 40.0), Color.rgb(20, 30, 40), pointSize: 20.0)
    let command = renderer.drawIr()[0]
    @Expect(command.kind, "text")
    @Expect(command.data.contains("\"anchor\":\"center\""))
    @Expect(command.data.contains("\"anchorX\":120"))
    @Expect(command.data.contains("\"anchorY\":220"))
    @Expect(command.data.contains("\"measuredWidth\":"))
    @Expect(command.data.contains("\"measuredHeight\":"))
    // One centered string is one command. A second, anchor-less copy would let a host
    // replay the same string twice.
    @Expect(renderer.drawIr().size, 1)
}

@Test
func aCenteredStringNamesWhereItsMeasurementCameFrom(): Unit {
    // Headless cannot run a real font backend, so the honest label is heuristic.
    // A presenter must be able to see that and refuse to pretend otherwise.
    let renderer = Renderer.recordingHeadless()
    renderer.textCenter("Ag", Rect(0.0, 0.0, 20.0, 20.0), Color.rgb(1, 2, 3))
    let command = renderer.drawIr()[0]
    @Expect(command.data.contains("\"metricsSource\":\"heuristic\""))
    @Expect(command.data.contains("\"metricsBackend\":\"heuristic\"") == false)
}

@Test
func aPlainTextDrawStillRecordsNoAnchor(): Unit {
    // Only a centered draw claims an anchor. A plain text call keeps its previous
    // shape so existing recordings replay unchanged.
    let renderer = Renderer.recordingHeadless()
    renderer.text("Plain", 5.0, 6.0, Color.rgb(9, 9, 9))
    let command = renderer.drawIr()[0]
    @Expect(!command.data.contains("\"anchor\":"))
    @Expect(command.data.contains("\"textOrigin\":\"top-left\""))
}

@Test
func recordingSwitchResetsOwnedLogAndDoesNotReplaceTheRenderer(): Unit {
    let renderer = Renderer.headless()
    renderer.setDrawIrRecording(true)
    renderer.text("Recorded", 1.0, 2.0, Color.rgb(10, 20, 30))
    @Expect(!renderer.drawIr().isEmpty())
    renderer.setDrawIrRecording(false)
    renderer.text("Not recorded", 1.0, 2.0, Color.rgb(10, 20, 30))
    @Expect(renderer.drawIr().isEmpty())
    @Expect(!renderer.drawIrEnabled())
}

@Test
func softFillRecordingKeepsHeadlessPureAndSerializesOwnedNativeMesh(): Unit {
    let renderer = Renderer.recordingHeadless()
    renderer.fillRoundedRectSoft(Rect(7.0, 9.0, 72.0, 38.0), 10.0,
        Color.rgba(16, 24, 40, 12), feather: 9.0)
    @Expect(renderer.drawIr()[0].data.contains("\"mesh\":null"))
    let geometry = GeometryBatch()
    try {
        let data = geometry.softFillDrawIr(Rect(7.0, 9.0, 72.0, 38.0), 10.0, 9.0)
        @Expect(data.contains("canghui.paint-mesh/v1"))
        @Expect(data.contains("\"vertices\":["))
        @Expect(data.contains("\"indices\":["))
    } finally { geometry.dispose() }
    renderer.releaseResources()
}
