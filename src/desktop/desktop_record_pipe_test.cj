package chui.desktop

import std.fs.{File, exists, removeIfExists}
import sdl.system.PerformanceClock

@Test
func recordProtocolDefaultsAndClamps(): Unit {
    @Expect(parseRecordInteger(Some(""), Int64(30), Int64(1), Int64(120)), Int64(30))
    @Expect(parseRecordInteger(None<String>, Int64(30), Int64(1), Int64(120)), Int64(30))
    @Expect(parseRecordInteger(Some("60"), Int64(30), Int64(1), Int64(120)), Int64(60))
    @Expect(parseRecordInteger(Some("0"), Int64(30), Int64(1), Int64(120)), Int64(1))
    @Expect(parseRecordInteger(Some("999"), Int64(30), Int64(1), Int64(120)), Int64(120))
    @Expect(parseRecordInteger(Some("-5"), Int64(30), Int64(1), Int64(120)), Int64(30))
    @Expect(parseRecordInteger(Some("abc"), Int64(30), Int64(1), Int64(120)), Int64(30))
    @Expect(parseRecordInteger(Some("12abc"), Int64(30), Int64(1), Int64(120)), Int64(30))
    @Expect(parseRecordInteger(Some("99999999999999999999"), Int64(30), Int64(1), Int64(120)), Int64(30))
}

@Test
func recordFrameBudgetDefaultsToFourSecondsAndClamps(): Unit {
    @Expect(recordFrameBudget(Int64(30), None<String>), Int64(120))
    @Expect(recordFrameBudget(Int64(60), None<String>), Int64(240))
    @Expect(recordFrameBudget(Int64(30), Some("0")), Int64(1))
    @Expect(recordFrameBudget(Int64(30), Some("36001")), Int64(36000))
    @Expect(recordFrameBudget(Int64(30), Some("90")), Int64(90))
}

@Test
func recordVirtualClockUsesFixedStep(): Unit {
    @Expect(recordVirtualDeltaMs(Int64(30)), UInt64(33))
    @Expect(recordVirtualDeltaMs(Int64(60)), UInt64(16))
    @Expect(recordVirtualDeltaMs(Int64(120)), UInt64(8))
    @Expect(recordVirtualDeltaMs(Int64(0)), UInt64(33))
}

@Test
func recordFfmpegCommandQuotesOutputAndNamesRawInput(): Unit {
    let command = recordFfmpegCommand(1280, 800, Int64(60), "/tmp/demo 60fps.mp4")
    @Expect(command.contains("-f rawvideo -pix_fmt rgba"))
    @Expect(command.contains("-s 1280x800 -r 60 -i pipe:0"))
    @Expect(command.contains("-c:v libx264"))
    @Expect(command.contains("-pix_fmt yuv420p -movflags +faststart"))
    @Expect(command.contains("'/tmp/demo 60fps.mp4'"))
    let quoted = recordShellQuote("a'b")
    @Expect(quoted, "'a'\\''b'")
}

@Test
func disabledRecordPipeIsInert(): Unit {
    let pipe = DesktopRecordPipe.disabled()
    @Expect(!pipe.enabled)
    @Expect(pipe.outputPath, "")
    @Expect(!pipe.shouldExit())
    @Expect(!pipe.writeRgbaFrame(Array<UInt8>(4, repeat: 0)))
    @Expect(pipe.capturedCount(), Int64(0))
    @Expect(pipe.close(), Int32(0))
}

@Test
func recordPipeWritesFramesAndClosesWhenBudgetIsMet(): Unit {
    let path = "/tmp/chui-record-pipe-test-${PerformanceClock.counter()}.bin"
    if (exists(path)) { removeIfExists(path) }
    // 'cat' stands in for ffmpeg: it stores exactly what the pipe carries.
    let command = "cat > " + recordShellQuote(path)
    let handle = recordPipeOpen(command)
    @Expect(!handle.isNull())
    let pipe = DesktopRecordPipe(true, path, Int64(30), Int64(2), 2, 2, handle)
    @Expect(pipe.enabled)
    let frame = Array<UInt8>(16, repeat: 0)
    for (i in 0..16) { frame[i] = UInt8(i + 1) }
    @Expect(pipe.writeRgbaFrame(frame))
    @Expect(!pipe.shouldExit())
    @Expect(pipe.capturedCount(), Int64(1))
    @Expect(!pipe.writeRgbaFrame(Array<UInt8>(15, repeat: 0)))
    @Expect(pipe.capturedCount(), Int64(1))
    @Expect(pipe.writeRgbaFrame(frame))
    @Expect(pipe.shouldExit())
    @Expect(pipe.close(), Int32(0))
    @Expect(pipe.close(), Int32(0))
    let bytes = File.readFrom(path)
    @Expect(bytes.size, 32)
    @Expect(bytes[0], UInt8(1))
    @Expect(bytes[31], UInt8(16))
    removeIfExists(path)
}
