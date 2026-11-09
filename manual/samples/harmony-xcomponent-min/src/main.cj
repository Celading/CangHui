package canghui_harmony_min

import std.env.getCommandLine
import chui.{DesktopApp, WindowSpec}

/**
 * Desktop preview entry (macOS/Windows/Linux). On Harmony this file is excluded
 * from the projection and the ArkTS host starts `runHarmonySample` instead.
 */
main(): Int64 {
    let args = getCommandLine()
    var width: Int32 = 960
    var height: Int32 = 640
    var i: Int64 = 0
    while (i < args.size) {
        if (args[i] == "--width" && i + 1 < args.size) {
            width = Int32.parse(args[i + 1])
        } else if (args[i] == "--height" && i + 1 < args.size) {
            height = Int32.parse(args[i + 1])
        }
        i += 1
    }
    let app = DesktopApp(WindowSpec("CangHui Harmony Sample", width, height, scale: 1.5))
    app.run {
        sampleView()
    }
    0
}
