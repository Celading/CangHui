/*
 * CangHui single-process native recording — desktop_record_pipe.cj
 *
 * Protocol (read once at DesktopApp construction):
 *   CANGHUI_RECORD_PIPE    output MP4 path; non-empty enables raw-RGBA pipe recording
 *   CANGHUI_RECORD_FPS     virtual fixed frame rate, default 30, clamped to 1..120
 *   CANGHUI_RECORD_FRAMES  total frames, default FPS * 4, clamped to 1..36000
 *
 * Zero PNG on disk: a persistent child process is started through POSIX popen:
 *   ffmpeg -y -loglevel error -f rawvideo -pix_fmt rgba -s WxH -r FPS -i pipe:0
 *          -c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p
 *          -movflags +faststart <OUT_MP4>
 * Each frame's RGBA bytes are written straight to that pipe. When the frame budget
 * is reached the pipe is flushed and closed, and pclose waits for ffmpeg to finish
 * writing the MP4 moov atom before the application exits with status 0.
 *
 * The virtual clock: in record mode DesktopApp advances ctx.frame by exactly
 * 1000 / FPS milliseconds per frame instead of reading the wall clock, so encoder
 * latency or a busy host cannot drop frames or speed animation up.
 */
package chui.desktop

import std.env.getVariable

// POSIX popen/fwrite/fflush/pclose. Windows names these _popen/_pclose and is not wired
// yet, so the declarations and the three calls below are guarded by the same host check
// that gates recordPipeSupportedOnHost().
@When[os == "macOS" || os == "Linux"]
foreign {
    func popen(command: CString, mode: CString): CPointer<Unit>
    func fwrite(ptr: CPointer<UInt8>, size: UIntNative, nmemb: UIntNative, stream: CPointer<Unit>): UIntNative
    func fflush(stream: CPointer<Unit>): Int32
    func pclose(stream: CPointer<Unit>): Int32
}

@When[os == "macOS" || os == "Linux"]
internal func recordPipeOpen(command: String): CPointer<Unit> {
    var handle = CPointer<Unit>()
    unsafe {
        let cCommand = LibC.mallocCString(command)
        try (commandResource = cCommand.asResource()) {
            let cMode = LibC.mallocCString("w")
            try (modeResource = cMode.asResource()) {
                handle = popen(commandResource.value, modeResource.value)
            }
        }
    }
    handle
}

@When[os == "macOS" || os == "Linux"]
internal func recordPipeWrite(handle: CPointer<Unit>, rgba: Array<UInt8>, count: Int64): Int64 {
    var written: UIntNative = UIntNative(0)
    unsafe {
        var borrowed = acquireArrayRawData(rgba)
        try {
            written = fwrite(borrowed.pointer, UIntNative(1), UIntNative(count), handle)
        } finally { releaseArrayRawData(borrowed) }
    }
    Int64(written)
}

@When[os == "macOS" || os == "Linux"]
internal func recordPipeClose(handle: CPointer<Unit>): Int32 {
    var exitCode: Int32 = 0
    unsafe {
        let _ = fflush(handle)
        exitCode = pclose(handle)
    }
    exitCode
}

@When[os != "macOS" && os != "Linux"]
internal func recordPipeOpen(_command: String): CPointer<Unit> {
    CPointer<Unit>()
}

@When[os != "macOS" && os != "Linux"]
internal func recordPipeWrite(_handle: CPointer<Unit>, _rgba: Array<UInt8>, _count: Int64): Int64 {
    0
}

@When[os != "macOS" && os != "Linux"]
internal func recordPipeClose(_handle: CPointer<Unit>): Int32 {
    0
}

internal let RECORD_FPS_DEFAULT: Int64 = 30
internal let RECORD_FPS_MIN: Int64 = 1
internal let RECORD_FPS_MAX: Int64 = 120
internal let RECORD_FRAMES_MIN: Int64 = 1
internal let RECORD_FRAMES_MAX: Int64 = 36000

internal func parseRecordInteger(raw: ?String, fallback: Int64, minValue: Int64, maxValue: Int64): Int64 {
    let text = match (raw) {
        case Some(value) => value
        case None => return fallback
    }
    if (text.isEmpty()) { return fallback }
    var acc: Int64 = 0
    for (ch in text.toRuneArray()) {
        let code = Int64(UInt32(ch))
        if (code < 48 || code > 57) { return fallback }
        if (acc > (Int64.Max - (code - 48)) / 10) { return fallback }
        acc = acc * 10 + (code - 48)
    }
    if (acc < minValue) { return minValue }
    if (acc > maxValue) { return maxValue }
    acc
}

internal func recordFrameBudget(fps: Int64, rawFrames: ?String): Int64 {
    let fallback = if (fps > Int64(0)) { fps * 4 } else { RECORD_FPS_DEFAULT * 4 }
    parseRecordInteger(rawFrames, fallback, RECORD_FRAMES_MIN, RECORD_FRAMES_MAX)
}

/**
 * Optional recording window size (CANGHUI_RECORD_WIDTH / CANGHUI_RECORD_HEIGHT).
 * Returns 0 when unset or invalid; DesktopApp then keeps the application's own spec.
 */
internal func recordWindowDimension(name: String): Int32 {
    let value = parseRecordInteger(getVariable(name), Int64(0), Int64(0), Int64(16384))
    if (value <= Int64(0)) { Int32(0) } else { Int32(value) }
}

internal func recordVirtualDeltaMs(fps: Int64): UInt64 {
    if (fps <= Int64(0)) { return UInt64(33) }
    let step = 1000 / fps
    if (step < Int64(1)) { UInt64(1) } else { UInt64(step) }
}

/** Shell-quotes one argument for the ffmpeg command line handed to popen. */
internal func recordShellQuote(value: String): String {
    let escaped = value.replace("'", "'\\''")
    "'" + escaped + "'"
}

internal func recordFfmpegCommand(width: Int32, height: Int32, fps: Int64, outputPath: String): String {
    "ffmpeg -y -loglevel error " +
        "-f rawvideo -pix_fmt rgba " +
        "-s ${width}x${height} -r ${fps} -i pipe:0 " +
        "-c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p -movflags +faststart " +
        recordShellQuote(outputPath)
}

/**
 * One recording session owned by a DesktopApp.
 *
 * Disabled when CANGHUI_RECORD_PIPE is unset or empty, or when the host is not
 * POSIX (Windows popen is not wired here). Disabled sessions ignore every call
 * so an application without recording behaves exactly as before.
 */
public class DesktopRecordPipe {
    /** True when a recorder pipe was opened and frames are accepted. */
    public let enabled: Bool
    /** Output MP4 path; empty when disabled. */
    public let outputPath: String
    /** Virtual frame rate, clamped to 1..120. */
    public let fps: Int64
    /** Frame budget, clamped to 1..36000. */
    public let maxFrames: Int64
    /** Frame width in pixels used in the ffmpeg command. */
    public let width: Int32
    /** Frame height in pixels used in the ffmpeg command. */
    public let height: Int32

    private var pipeHandle: CPointer<Unit> = CPointer<Unit>()
    private var framesWritten: Int64 = 0
    private var closed: Bool = false
    private var lastError: String = ""

    internal init(
        enabled: Bool,
        outputPath: String,
        fps: Int64,
        maxFrames: Int64,
        width: Int32,
        height: Int32,
        pipeHandle: CPointer<Unit>,
        lastError!: String = ""
    ) {
        this.enabled = enabled
        this.outputPath = outputPath
        this.fps = fps
        this.maxFrames = maxFrames
        this.width = width
        this.height = height
        this.pipeHandle = pipeHandle
        this.closed = !enabled
        this.lastError = lastError
    }

    /** A disabled session; every operation is a no-op. */
    public static func disabled(): DesktopRecordPipe {
        DesktopRecordPipe(false, "", RECORD_FPS_DEFAULT, 0, 0, 0, CPointer<Unit>())
    }

    /**
     * Reads the CANGHUI_RECORD_* protocol from the environment and starts ffmpeg.
     * Returns a disabled session when the protocol is off or the pipe cannot open.
     */
    public static func openFromEnv(width: Int32, height: Int32): DesktopRecordPipe {
        let rawPath = getVariable("CANGHUI_RECORD_PIPE") ?? ""
        let fps = parseRecordInteger(getVariable("CANGHUI_RECORD_FPS"), RECORD_FPS_DEFAULT,
            RECORD_FPS_MIN, RECORD_FPS_MAX)
        let maxFrames = recordFrameBudget(fps, getVariable("CANGHUI_RECORD_FRAMES"))
        if (rawPath.isEmpty() || width <= 0 || height <= 0) {
            return DesktopRecordPipe(false, "", fps, maxFrames, width, height, CPointer<Unit>())
        }
        if (!recordPipeSupportedOnHost()) {
            return DesktopRecordPipe(false, rawPath, fps, maxFrames, width, height, CPointer<Unit>(),
                lastError: "recording pipe requires a POSIX host")
        }
        let command = recordFfmpegCommand(width, height, fps, rawPath)
        let handle = recordPipeOpen(command)
        if (handle.isNull()) {
            return DesktopRecordPipe(false, rawPath, fps, maxFrames, width, height, CPointer<Unit>(),
                lastError: "could not start the ffmpeg recording pipe")
        }
        DesktopRecordPipe(true, rawPath, fps, maxFrames, width, height, handle)
    }

    /** Strictly fixed per-frame step in milliseconds; never zero. */
    public func virtualDeltaMs(): UInt64 {
        recordVirtualDeltaMs(fps)
    }

    /** Total frames recorded so far. */
    public func capturedCount(): Int64 {
        framesWritten
    }

    /** Why an enabled request ended up disabled; empty when it opened normally. */
    public func errorDetail(): String {
        lastError
    }

    /**
     * Writes one tightly packed RGBA frame (width * height * 4 bytes) to the encoder
     * pipe. Returns false when disabled, closed, too short, or the write was short;
     * a short write closes the pipe so the caller stops recording.
     */
    public func writeRgbaFrame(rgba: Array<UInt8>): Bool {
        if (!enabled || closed || pipeHandle.isNull()) { return false }
        let expected = Int64(width) * Int64(height) * 4
        if (Int64(rgba.size) < expected) { return false }
        let written = recordPipeWrite(pipeHandle, rgba, expected)
        if (written != expected) {
            lastError = "short write to the recording pipe (${written} of ${expected} bytes)"
            close()
            return false
        }
        framesWritten += 1
        true
    }

    /** True once the frame budget is met or the pipe was closed by a write failure. */
    public func shouldExit(): Bool {
        enabled && (closed || framesWritten >= maxFrames)
    }

    /** Flushes and closes the pipe, waiting for ffmpeg to finish the MP4. */
    public func close(): Int32 {
        if (closed || pipeHandle.isNull()) {
            closed = true
            return 0
        }
        let exitCode = recordPipeClose(pipeHandle)
        pipeHandle = CPointer<Unit>()
        closed = true
        exitCode
    }
}

@When[os == "macOS" || os == "Linux"]
internal func recordPipeSupportedOnHost(): Bool {
    true
}

@When[os != "macOS" && os != "Linux"]
internal func recordPipeSupportedOnHost(): Bool {
    false
}
