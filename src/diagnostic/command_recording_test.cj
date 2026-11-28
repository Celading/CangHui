package chui.diagnostic

import std.collection.ArrayList
import sdl.{DrawIrCommand}

/*
 * Counterexamples for debug command recording and replay.
 *
 * Replay is the dangerous half. A recording replayed against the wrong frame, viewport or scale does
 * not fail loudly — it draws a plausible frame that does not correspond to what the user saw, and a
 * reviewer looking at the output cannot tell. Every test here is about a replay that must refuse
 * rather than produce an image.
 *
 * The second hazard is the recording itself carrying something it must not: a pointer, a native
 * handle, an absolute path, or raw text the user typed.
 */

private func aRecording(): CommandRecording {
    CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: UInt64(42),
        surfaceGeneration: UInt64(1),
        viewportWidth: 800,
        viewportHeight: 600,
        displayScale: 2.0,
        backend: "metal",
        commands: [
            DrawIrCommand("scene.begin", "", data: "\"width\":800,\"height\":600"),
            DrawIrCommand("paint.fill", "panel", data: "\"x\":8,\"y\":8,\"width\":100,\"height\":40"),
        ])
}

@Test
func aRecordingFromAnotherFrameIsRejectedRatherThanReplayed(): Unit {
    // The frame identity is half of a recording. Replaying 42's commands against 43 draws a frame
    // the user never saw, and nothing downstream can notice.
    let recording = aRecording()
    let verdict = recording.acceptsReplay(frameId: UInt64(43), surfaceGeneration: UInt64(1))
    @Expect(verdict.reason(), "stale-frame")
}

@Test
func theSameFrameCounterOnAnotherSurfaceIsADifferentRecording(): Unit {
    // A surface swap resets nothing about the counter, so pairing must include the generation.
    let recording = aRecording()
    let verdict = recording.acceptsReplay(frameId: UInt64(42), surfaceGeneration: UInt64(2))
    @Expect(verdict.reason(), "stale-surface")
}

@Test
func aMismatchedViewportIsRejected(): Unit {
    // Commands carry absolute coordinates; replaying at another size puts content off-screen or in
    // the wrong place without any error.
    let recording = aRecording()
    let verdict = recording.acceptsGeometry(viewportWidth: 1024, viewportHeight: 600, displayScale: 2.0)
    @Expect(verdict.reason(), "viewport-mismatch")
}

@Test
func aMismatchedScaleIsRejected(): Unit {
    // A moved window across displays changes the scale; the same commands then describe a layout
    // nobody is looking at.
    let recording = aRecording()
    let verdict = recording.acceptsGeometry(viewportWidth: 800, viewportHeight: 600, displayScale: 1.0)
    @Expect(verdict.reason(), "scale-mismatch")
}

@Test
func anUnknownProtocolVersionIsRejectedNotTreatedAsCurrent(): Unit {
    // Forward compatibility is not a kindness here: a newer recording may carry commands this
    // build renders differently.
    let recording = CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION + 1,
        frameId: UInt64(1), surfaceGeneration: UInt64(0),
        viewportWidth: 100, viewportHeight: 100, displayScale: 1.0, backend: "metal",
        commands: [])
    let verdict = recording.acceptsProtocol()
    @Expect(verdict.reason(), "unknown-protocol")
}

@Test
func anOversizedRecordingIsRejectedBeforeItIsReplayed(): Unit {
    // A bounded recorder is only bounded if the reader enforces the bound too; a file can arrive
    // from anywhere.
    var many = ArrayList<DrawIrCommand>()
    for (i in 0..REPLAY_MAX_COMMANDS + 10) {
        many.add(DrawIrCommand("paint.fill", "", data: "\"x\":${i}"))
    }
    let recording = CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: UInt64(1), surfaceGeneration: UInt64(0),
        viewportWidth: 100, viewportHeight: 100, displayScale: 1.0, backend: "metal",
        commands: many.toArray())
    // Asserted through the replay entry point, not the size helper: a bound that only holds when
    // the caller remembers to ask is not enforced.
    let verdict = recording.acceptsReplay(frameId: UInt64(1), surfaceGeneration: UInt64(0))
    @Expect(verdict.reason(), "too-many-commands")
}

@Test
func aRecordingNeverCarriesAPointerOrHostPath(): Unit {
    // The recorder refuses these at capture time, so the file on disk cannot contain them.
    @Expect(commandRecordingFieldIsSafe("panel"))
    @Expect(!commandRecordingFieldIsSafe("0x7ffee3a2b1c0"))
    @Expect(!commandRecordingFieldIsSafe("/" + "Us" + "ers" + "/someone/file"))
    @Expect(!commandRecordingFieldIsSafe("ptr=0x1234"))
}

@Test
func aRecordingRoundTripsThroughItsLineForm(): Unit {
    // A recording that cannot be read back is not a recording. The line form is the whole file.
    let recording = aRecording()
    let decoded = CommandRecording.parse(recording.describe())
    var parsed = false
    var frameMatches = false
    var surfaceMatches = false
    var countMatches = false
    var widthMatches = false
    match (decoded) {
        case Some(value) =>
            parsed = true
            frameMatches = value.frameId == recording.frameId
            surfaceMatches = value.surfaceGeneration == recording.surfaceGeneration
            countMatches = Int64(value.commands.size) == Int64(recording.commands.size)
            widthMatches = value.viewportWidth == recording.viewportWidth
        case None => ()
    }
    @Expect(parsed)
    @Expect(frameMatches)
    @Expect(surfaceMatches)
    @Expect(countMatches)
    @Expect(widthMatches)
}

@Test
func aMalformedLineIsRejectedInsteadOfGuessedAt(): Unit {
    @Expect(CommandRecording.parse("").isNone())
    @Expect(CommandRecording.parse("protocol=nonsense").isNone())
    @Expect(CommandRecording.parse("protocol=canghui.command.recording.v1").isNone())
}

@Test
func textIsRecordedAsATokenNotAsTheUsersWords(): Unit {
    // Ordinary input reaches the recording as a field token, length and digest. The words
    // themselves stay out of a file that may be attached to a bug report.
    let token = textFieldToken("secret plans")
    @Expect(!token.contains("secret"))
    @Expect(!token.contains("plans"))
    @Expect(token.contains("len=12"))
    // The same text yields the same token, so a replay can still prove the field did not change.
    @Expect(textFieldToken("secret plans"), token)
    @Expect(textFieldToken("secret planz") != token)
}

@Test
func anUnsafePayloadIsRefusedByTheReplayEntryPointNotJustByTheHelper(): Unit {
    // Same reasoning as the size bound: the helper existing is not the guarantee. The recorded
    // command carries a pointer shape, and replay admission has to refuse it.
    let hex = "0x" + "7ffee3a2b1c0"
    let recording = CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: UInt64(1), surfaceGeneration: UInt64(0),
        viewportWidth: 100, viewportHeight: 100, displayScale: 1.0, backend: "metal",
        commands: [DrawIrCommand("paint.fill", "", data: "\"ptr\":\"${hex}\"")])
    let verdict = recording.acceptsReplay(frameId: UInt64(1), surfaceGeneration: UInt64(0))
    @Expect(verdict.reason(), "unsafe-payload")
}

@Test
func aPathShapedBackendIsRedactedInTheRecordingLine(): Unit {
    // The envelope's backend field bypassed the payload filter, which is the same leak the platform
    // receipt had. A recording is a file that may be attached to a bug report.
    let slash = "/"
    let path = slash + "Us" + "ers" + slash + "alice" + slash + "renderer"
    let recording = CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: UInt64(1), surfaceGeneration: UInt64(0),
        viewportWidth: 100, viewportHeight: 100, displayScale: 1.0, backend: path,
        commands: [])
    let line = recording.describe()
    @Expect(!line.contains(slash + "Us" + "ers" + slash))
    @Expect(!line.contains("alice"))
}
