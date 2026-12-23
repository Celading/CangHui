package cuic

import std.collection.HashMap

@Test
func prntrecParsesProtocolOptions(): Unit {
    let options = parsePrntrecOptions([
        "macos", "--app", "./target/release/bin/main", "--fps", "60", "--duration", "4.0",
        "--width", "1280", "--height", "800", "--out", "demo_60fps.mp4", "--", "--scene", "menu"], 0)
    @Expect(options.platform, "macos")
    @Expect(options.app, "./target/release/bin/main")
    @Expect(options.fps, Int64(60))
    @Expect(options.frames, Int64(240))
    @Expect(options.width, Int64(1280))
    @Expect(options.height, Int64(800))
    @Expect(options.out, "demo_60fps.mp4")
    @Expect(options.appArgs.size, 2)
    @Expect(options.appArgs[0], "--scene")
    @Expect(options.mode, "release")
}

@Test
func prntrecDefaultsToFourSecondsAtThirtyFps(): Unit {
    let options = parsePrntrecOptions(["--app", "/bin/app", "--out", "a.mp4"], 0)
    @Expect(options.fps, Int64(30))
    @Expect(options.frames, Int64(120))
    @Expect(options.width, Int64(0))
    @Expect(options.height, Int64(0))
}

@Test
func prntrecRejectsInvalidOptions(): Unit {
    expectPrntrecRefused(["--app", "/bin/app"])
    expectPrntrecRefused(["--out", "a.mp4"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.png"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--fps", "0"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--fps", "121"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--frames", "0"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--frames", "36001"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--duration", "0"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--duration", "abc"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--frames", "10", "--duration", "1.0"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--script", "x"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--bogus"])
    expectPrntrecRefused(["--app", "/bin/app", "--out", "a.mp4", "--mode", "fast"])
}

@Test
func prntrecEnvironmentSetsTheRecordProtocol(): Unit {
    let inherited = HashMap<String, String>()
    inherited.add("KEEP", "yes")
    let environment = prntrecEnvironment(inherited, "/tmp/out.mp4", Int64(60), Int64(240))
    @Expect(environment.get("KEEP") ?? "", "yes")
    @Expect(environment.get("CANGHUI_RECORD_PIPE") ?? "", "/tmp/out.mp4")
    @Expect(environment.get("CANGHUI_RECORD_FPS") ?? "", "60")
    @Expect(environment.get("CANGHUI_RECORD_FRAMES") ?? "", "240")
    @Expect(environment.get("SDL_VIDEODRIVER") ?? "", "dummy")
    @Expect(!environment.contains("CANGHUI_RECORD_WIDTH"))
    let sized = prntrecEnvironment(inherited, "/tmp/out.mp4", Int64(30), Int64(120), width: Int64(1280), height: Int64(800))
    @Expect(sized.get("CANGHUI_RECORD_WIDTH") ?? "", "1280")
    @Expect(sized.get("CANGHUI_RECORD_HEIGHT") ?? "", "800")
    let explicit = HashMap<String, String>()
    explicit.add("SDL_VIDEODRIVER", "cocoa")
    let kept = prntrecEnvironment(explicit, "/tmp/out.mp4", Int64(30), Int64(120))
    @Expect(kept.get("SDL_VIDEODRIVER") ?? "", "cocoa")
}

private func expectPrntrecRefused(args: Array<String>): Unit {
    var refused = false
    try { let _ = parsePrntrecOptions(args, 0) } catch (_: CuicError) { refused = true }
    @Expect(refused)
}
