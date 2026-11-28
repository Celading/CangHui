package chui.diagnostic

import sdl.{DrawIrCommand, Renderer}

/*
 * Release-side recording.
 *
 * A default release binary carries no recorder route: capture returns an empty recording and
 * nothing reads the draw IR. The types exist so a consumer that explicitly enables the GuardKit
 * package still compiles, which is what lets the artifact check distinguish "excluded" from
 * "deleted from the API".
 */

@When[!debug]
public func recordFrameCommands(
    frameId!: UInt64,
    surfaceGeneration!: UInt64,
    viewportWidth!: Int64,
    viewportHeight!: Int64,
    displayScale!: Float32,
    backend!: String,
    commands!: Array<DrawIrCommand>
): CommandRecording {
    if (frameId > 0 || surfaceGeneration > 0 || viewportWidth > 0 || viewportHeight > 0 ||
        displayScale > 0.0 || !backend.isEmpty() || !commands.isEmpty()) { () }
    CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: frameId,
        surfaceGeneration: surfaceGeneration,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        displayScale: displayScale,
        backend: backend,
        commands: Array<DrawIrCommand>())
}

@When[!debug]
public func recordCurrentFrame(
    renderer: Renderer,
    frameId!: UInt64,
    surfaceGeneration!: UInt64,
    viewportWidth!: Int64,
    viewportHeight!: Int64,
    displayScale!: Float32,
    backend!: String
): CommandRecording {
    // The renderer is unused in release: the route is inert, and naming it keeps the signature
    // identical so a consumer compiles unchanged.
    let _ = renderer
    recordFrameCommands(
        frameId: frameId,
        surfaceGeneration: surfaceGeneration,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        displayScale: displayScale,
        backend: backend,
        commands: Array<DrawIrCommand>())
}
