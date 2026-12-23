package cuic

import std.collection.{ArrayList, HashMap}
import std.convert.*
import std.env.getVariables
import std.fs.{Directory, Path, exists, removeIfExists}
import std.process.{ProcessRedirect, executeWithOutput, launch}

/*
 * cuic prntrec — single-process, zero-PNG native recording driver.
 *
 * The application itself owns the recording (CANGHUI_RECORD_PIPE protocol in
 * chui.desktop): it pipes raw RGBA frames straight to ffmpeg and exits when the
 * frame budget is reached. This command only resolves the executable, fills in
 * the protocol environment, checks that ffmpeg is present, and waits.
 */

let PRNTREC_FPS_DEFAULT: Int64 = 30
let PRNTREC_FPS_MIN: Int64 = 1
let PRNTREC_FPS_MAX: Int64 = 120
let PRNTREC_FRAMES_MIN: Int64 = 1
let PRNTREC_FRAMES_MAX: Int64 = 36000
let PRNTREC_DURATION_DEFAULT: Float64 = 4.0
let PRNTREC_DURATION_MAX: Float64 = 3600.0

class PrntrecOptions {
    let platform: String
    let app: String
    let out: String
    let fps: Int64
    let frames: Int64
    let width: Int64
    let height: Int64
    let mode: String
    let project: String
    let appArgs: Array<String>

    init(
        platform: String,
        app: String,
        out: String,
        fps: Int64,
        frames: Int64,
        width: Int64,
        height: Int64,
        mode: String,
        project: String,
        appArgs: Array<String>
    ) {
        this.platform = platform
        this.app = app
        this.out = out
        this.fps = fps
        this.frames = frames
        this.width = width
        this.height = height
        this.mode = mode
        this.project = project
        this.appArgs = appArgs
    }
}

func prntrecPositiveInt(option: String, raw: String, minValue: Int64, maxValue: Int64): Int64 {
    var acc: Int64 = 0
    let runes = raw.toRuneArray()
    if (runes.size == 0) { throw CuicError("${option} requires an integer") }
    for (ch in runes) {
        let code = Int64(UInt32(ch))
        if (code < 48 || code > 57) { throw CuicError("${option} requires an integer") }
        if (acc > (Int64.Max - (code - 48)) / 10) { throw CuicError("${option} is out of range") }
        acc = acc * 10 + (code - 48)
    }
    if (acc < minValue || acc > maxValue) {
        throw CuicError("${option} must be between ${minValue} and ${maxValue}")
    }
    acc
}

func prntrecDurationFrames(raw: String, fps: Int64): Int64 {
    let seconds = try {
        Float64.parse(raw)
    } catch (_: Exception) {
        throw CuicError("--duration requires a positive number of seconds")
    }
    if (!(seconds > 0.0) || seconds > PRNTREC_DURATION_MAX) {
        throw CuicError("--duration must be greater than 0 and at most ${Int64(PRNTREC_DURATION_MAX)} seconds")
    }
    let frames = Int64(seconds * Float64(fps) + 0.5)
    if (frames < PRNTREC_FRAMES_MIN) { return PRNTREC_FRAMES_MIN }
    if (frames > PRNTREC_FRAMES_MAX) { return PRNTREC_FRAMES_MAX }
    frames
}

func parsePrntrecOptions(args: Array<String>, start: Int64): PrntrecOptions {
    var platform = hostPlatform()
    var app = ""
    var out = ""
    var fps: Int64 = PRNTREC_FPS_DEFAULT
    var frames: Int64 = -1
    var durationSet = false
    var durationFrames: Int64 = 0
    var width: Int64 = 0
    var height: Int64 = 0
    var mode = "release"
    var project = ""
    let appArgs = ArrayList<String>()
    var i = start
    if (i < args.size && isPlatform(args[i])) { platform = normalizePlatform(args[i]); i += 1 }
    while (i < args.size) {
        let current = args[i]
        if (current == "--") {
            i += 1
            while (i < args.size) { appArgs.add(args[i]); i += 1 }
            break
        }
        if (current == "--app") {
            if (!app.isEmpty() || i + 1 >= args.size || args[i + 1].isEmpty() || startsWithText(args[i + 1], "-")) {
                throw CuicError("--app requires one executable path")
            }
            app = args[i + 1]; i += 2; continue
        }
        if (current == "--out" || current == "-o") {
            if (!out.isEmpty() || i + 1 >= args.size || args[i + 1].isEmpty() || startsWithText(args[i + 1], "-")) {
                throw CuicError("--out requires one .mp4 path")
            }
            out = args[i + 1]; i += 2; continue
        }
        if (current == "--fps") {
            if (i + 1 >= args.size) { throw CuicError("--fps requires an integer") }
            fps = prntrecPositiveInt("--fps", args[i + 1], PRNTREC_FPS_MIN, PRNTREC_FPS_MAX)
            i += 2; continue
        }
        if (current == "--frames") {
            if (i + 1 >= args.size) { throw CuicError("--frames requires an integer") }
            frames = prntrecPositiveInt("--frames", args[i + 1], PRNTREC_FRAMES_MIN, PRNTREC_FRAMES_MAX)
            i += 2; continue
        }
        if (current == "--duration") {
            if (i + 1 >= args.size) { throw CuicError("--duration requires seconds") }
            durationFrames = prntrecDurationFrames(args[i + 1], fps)
            durationSet = true
            i += 2; continue
        }
        if (current == "--width") {
            if (i + 1 >= args.size) { throw CuicError("--width requires an integer") }
            width = prntrecPositiveInt("--width", args[i + 1], 1, 16384)
            i += 2; continue
        }
        if (current == "--height") {
            if (i + 1 >= args.size) { throw CuicError("--height requires an integer") }
            height = prntrecPositiveInt("--height", args[i + 1], 1, 16384)
            i += 2; continue
        }
        if (current == "--mode") {
            if (i + 1 >= args.size) { throw CuicError("--mode requires release or debug") }
            mode = normalizeBuildMode(args[i + 1])
            i += 2; continue
        }
        if (current == "--project") {
            if (!project.isEmpty() || i + 1 >= args.size || args[i + 1].isEmpty() || startsWithText(args[i + 1], "-")) {
                throw CuicError("--project requires one directory")
            }
            project = args[i + 1]; i += 2; continue
        }
        if (current == "--script") {
            throw CuicError("--script (frame-numbered event injection) is reserved for a later phase and not implemented")
        }
        if (startsWithText(current, "-")) { throw CuicError("unknown prntrec option '${current}'") }
        throw CuicError("prntrec takes options only; use --app <executable> and -- <app args...>")
    }
    if (app.isEmpty()) { throw CuicError("prntrec requires --app <executable>") }
    if (out.isEmpty()) { throw CuicError("prntrec requires --out <file.mp4>") }
    if (!endsWithText(out, ".mp4") && !endsWithText(out, ".MP4")) {
        throw CuicError("prntrec --out must end in .mp4")
    }
    if (frames >= 0 && durationSet) {
        throw CuicError("--frames and --duration are mutually exclusive")
    }
    let resolvedFrames = if (frames >= 0) { frames } else if (durationSet) { durationFrames }
        else { prntrecDurationFrames("${PRNTREC_DURATION_DEFAULT}", fps) }
    PrntrecOptions(platform, app, out, fps, resolvedFrames, width, height, mode, project, appArgs.toArray())
}

/** Builds the protocol environment for one recording run, inheriting the caller's. */
func prntrecEnvironment(
    base: HashMap<String, String>,
    outPath: String,
    fps: Int64,
    frames: Int64,
    width!: Int64 = 0,
    height!: Int64 = 0
): HashMap<String, String> {
    let environment = HashMap<String, String>()
    for ((key, value) in base) { environment.add(key, value) }
    environment.add("CANGHUI_RECORD_PIPE", outPath)
    environment.add("CANGHUI_RECORD_FPS", fps.toString())
    environment.add("CANGHUI_RECORD_FRAMES", frames.toString())
    if (width > 0) { environment.add("CANGHUI_RECORD_WIDTH", width.toString()) }
    if (height > 0) { environment.add("CANGHUI_RECORD_HEIGHT", height.toString()) }
    if (!environment.contains("SDL_VIDEODRIVER")) {
        environment.add("SDL_VIDEODRIVER", "dummy")
    }
    if (!environment.contains("cjProcessorNum") && hostPlatform() == "macos") {
        environment.add("cjProcessorNum", "1")
    }
    environment
}

func prntrecResolveExecutable(app: String, project: String): String {
    let candidate = if (startsWithText(app, "/") || isWindowsAbsolute(app)) { app } else {
        joinPath(if (project.isEmpty()) { currentDirectory() } else { project }, app)
    }
    if (!exists(candidate)) {
        throw CuicError("prntrec --app executable was not found: ${candidate}")
    }
    candidate
}

func prntrecFfmpegAvailable(): Bool {
    let command = if (hostPlatform() == "windows") { "where" } else { "which" }
    try {
        let (code, out, _) = executeWithOutput(command, ["ffmpeg"])
        code == 0 && String.fromUtf8(out).size > 0
    } catch (_: Exception) { false }
}

func prntrecCommand(args: Array<String>, start: Int64): Int64 {
    let options = parsePrntrecOptions(args, start)
    if (!prntrecFfmpegAvailable()) {
        throw CuicError("prntrec requires ffmpeg on PATH (it encodes the raw frame pipe to H.264 MP4)")
    }
    let executable = prntrecResolveExecutable(options.app, options.project)
    let outAbsolute = if (startsWithText(options.out, "/") || isWindowsAbsolute(options.out)) { options.out } else {
        joinPath(currentDirectory(), options.out)
    }
    let parent = parentPath(outAbsolute)
    if (parent.size > 0 && !exists(parent)) { Directory.create(parent, recursive: true) }
    removeIfExists(outAbsolute)
    var environment = HashMap<String, String>()
    for ((key, value) in getVariables()) { environment.add(key, value) }
    let framework = try {
        resolveFrameworkRoot(options.project)
    } catch (_: Exception) { "" }
    if (!framework.isEmpty()) {
        let sdl = joinPath(framework, "sdl/.sdl3")
        let runtime = cangjieRuntimeLibraryDirectory()
        if (hostPlatform() == "macos") {
            environment.add("DYLD_LIBRARY_PATH", "${runtime}:${sdl}:${readEnv("DYLD_LIBRARY_PATH")}")
        } else if (hostPlatform() == "windows") {
            environment.add("PATH", "${runtime};${sdl};${readEnv("PATH")}")
        } else {
            environment.add("LD_LIBRARY_PATH", "${runtime}:${sdl}:${readEnv("LD_LIBRARY_PATH")}")
        }
        environment.add("CANGHUI_HARMONYOS_SANS", runtimeHarmonyFont(framework))
    }
    let recording = prntrecEnvironment(environment, outAbsolute, options.fps, options.frames,
        width: options.width, height: options.height)
    let workingDirectory = if (options.project.isEmpty()) { currentDirectory() } else { options.project }
    println("==> recording ${basename(executable)} at ${options.fps} fps, ${options.frames} frames -> ${outAbsolute}")
    let code = try {
        let process = launch(
            executable,
            options.appArgs,
            workingDirectory: Path(workingDirectory),
            environment: workingDirectoryEnvironment(workingDirectory, recording),
            stdIn: ProcessRedirect.Inherit,
            stdOut: ProcessRedirect.Inherit,
            stdErr: ProcessRedirect.Inherit
        )
        process.wait()
    } catch (e: Exception) {
        println("error: failed to execute ${executable}: ${e.message}")
        127
    }
    if (code != 0) { return code }
    if (!exists(outAbsolute)) {
        throw CuicError("application exited without producing the recording: ${outAbsolute}")
    }
    println("recording: ${outAbsolute}")
    0
}
