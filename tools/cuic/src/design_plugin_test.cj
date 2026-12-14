package cuic

import std.fs.{Directory, exists, removeIfExists}

@Test
func designPluginIsOptionalAndReportsItsState(): Unit {
    // The design surface is its own project. A checkout with no plugin configured reports that fact
    // and still answers the installer question with a normal exit.
    @Expect(designPluginStatusCommand() == 0)
}

@Test
func designPluginRefusesToInventACanvas(): Unit {
    // Without a plugin the caller asked for a canvas and would get nothing. An empty result would
    // read as a page with no controls, which is a wrong answer rather than an absent tool.
    if (resolveDesignPlugin().isNone()) {
        var refused = false
        try {
            let _ = renderCanvasWithPlugin("{}", "probe")
        } catch (error: CuicError) {
            refused = true
            @Expect(error.message.contains("not installed"))
        }
        @Expect(refused)
    }
}

@Test
func designPluginExchangeReplacesAStaleExchange(): Unit {
    // The work directory is reused per probe. A second run must replace the previous snapshot
    // instead of failing on an existing file, and a canvas from an earlier run must not survive
    // as if this run wrote it.
    let fixture = "target/design-plugin-exchange-fixture"
    try {
        if (!exists(fixture)) { Directory.create(fixture, recursive: true) }
        let snapshot = fixture + "/snapshot.json"
        writeDesignText(snapshot, "first")
        writeDesignText(snapshot, "second")
        @Expect(readDesignText(snapshot) == "second")
        let canvas = fixture + "/canvas.hmd"
        writeDesignText(canvas, "stale")
        let _ = removeIfExists(canvas)
        @Expect(!exists(canvas))
    } finally {
        let _ = removeIfExists(fixture, recursive: true)
    }
}
