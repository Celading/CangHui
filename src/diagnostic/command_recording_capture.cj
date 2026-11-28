package chui.diagnostic

import std.collection.ArrayList
import sdl.{DrawIrCommand, Renderer}

/*
 * Debug-side capture. The release counterpart in command_recording_release.cj keeps the same
 * signature and records nothing.
 */

/**
 * Records one frame's draw commands.
 *
 * Commands whose payload would carry a pointer or a host path are dropped rather than sanitised:
 * a replay that silently omitted part of a frame would render something the user never saw, and a
 * diagnostic file is more useful with a recorded gap than with a rewritten command.
 */
@When[debug]
public func recordFrameCommands(
    frameId!: UInt64,
    surfaceGeneration!: UInt64,
    viewportWidth!: Int64,
    viewportHeight!: Int64,
    displayScale!: Float32,
    backend!: String,
    commands!: Array<DrawIrCommand>
): CommandRecording {
    let kept = ArrayList<DrawIrCommand>()
    for (command in commands) {
        if (kept.size >= REPLAY_MAX_COMMANDS) { break }
        if (Int64(command.data.size) > REPLAY_MAX_COMMAND_BYTES) { break }
        if (!commandRecordingFieldIsSafe(command.data) ||
            !commandRecordingFieldIsSafe(command.scope) ||
            !commandRecordingFieldIsSafe(command.kind)) { continue }
        kept.add(command)
    }
    CommandRecording(
        protocolVersion: COMMAND_RECORDING_PROTOCOL_VERSION,
        frameId: frameId,
        surfaceGeneration: surfaceGeneration,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        displayScale: displayScale,
        backend: backend,
        commands: kept.toArray())
}

/**
 * Records what the renderer was told during the current frame.
 *
 * `renderer.drawIr()` is the recording headless renderer's own command list, so the recording is
 * the renderer's view rather than a second reconstruction of it.
 */
@When[debug]
public func recordCurrentFrame(
    renderer: Renderer,
    frameId!: UInt64,
    surfaceGeneration!: UInt64,
    viewportWidth!: Int64,
    viewportHeight!: Int64,
    displayScale!: Float32,
    backend!: String
): CommandRecording {
    recordFrameCommands(
        frameId: frameId,
        surfaceGeneration: surfaceGeneration,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        displayScale: displayScale,
        backend: backend,
        commands: renderer.drawIr())
}
