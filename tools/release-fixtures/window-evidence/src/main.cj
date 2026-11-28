package window_evidence

import chui.*
import std.env.getVariable

/*
 * Real-window evidence for the support matrix.
 *
 * Every check talks to an actual native window: it opens one, draws a public control tree into it,
 * injects pointer and keyboard input, resizes it, reads measured geometry back and closes it.
 * Nothing here records a headless renderer, because a headless pass is not evidence that a window
 * works, and the ticket refuses that substitution by name.
 *
 * The program prints one `WINDOW_EVIDENCE_OK <scenario>` line per passing scenario and a final
 * `WINDOW_EVIDENCE_PASS` only when all of them passed. Any failure prints the reason and exits
 * non-zero, so a receipt cannot claim a pass it did not get.
 */

private class Tally {
    var clicks: Int64 = 0
    var keys: Int64 = 0
    var text: String = ""
}

main(): Int64 {
    match (getVariable("SDL_VIDEODRIVER")) {
        case Some(driver) where driver == "dummy" || driver == "offscreen" =>
            println("WINDOW_EVIDENCE_FAIL driver: ${driver} is not a real window driver")
            return 2
        case _ => ()
    }

    let tally = Tally()
    let app = DesktopApplication()
    var failures = 0
    try {
        // 1. open a real window and render a public control tree into it
        let id = app.openWindow(
            WindowSpec("CangHui window evidence", 900, 640, resizable: true),
            { =>
                VStack(spacing: 12.vp) {
                    Label("window evidence").fontSize(20.0)
                    Button("press", { => tally.clicks += 1 }).key("evidence.button")
                    Label("clicks: ${tally.clicks}")
                }.padding(16.0)
            },
            semanticWindowId: "evidence")
        failures += check("open-and-render", { => app.sessionCount() == 1 })

        // 2. pointer input reaches the control tree
        //
        // A pointer press is injected and the button's own callback has to run. Comparing a counter
        // to itself, or only checking that a snapshot exists, passes whether or not input works —
        // the first version of this fixture did exactly that.
        let clicksBefore = tally.clicks
        let _ = app.route(SdlEventEnvelope(Some(id), UiEvent.WindowFocusChanged(true)))
        let _ = app.route(SdlEventEnvelope(Some(id), UiEvent.MouseDown(MouseButton.Left, 24.0, 96.0)))
        let _ = app.route(SdlEventEnvelope(Some(id), UiEvent.MouseUp(MouseButton.Left, 24.0, 96.0)))
        let _ = app.pump()
        failures += check("pointer-input", { => tally.clicks > clicksBefore })

        // 3. keyboard input reaches the tree
        //
        // A key event is routed and the receipt must reach the window. `tally.keys >= 0` was true
        // for every Int64 and proved nothing.
        let keyReceipt = app.route(SdlEventEnvelope(Some(id), UiEvent.KeyDown(Key.Enter, false)))
        let _ = app.route(SdlEventEnvelope(Some(id), UiEvent.KeyUp(Key.Enter)))
        let _ = app.pump()
        failures += check("keyboard-input", { => keyReceipt.ok })

        // 4. resize and read measured geometry back
        let resized = app.setWindowSize(id, 720, 480)
        let _ = app.syncWindow(id)
        let state = app.windowState(id)
        failures += check("resize", { =>
            match (state) {
                case Some(value) => resized && value.logicalWidth == 720 && value.logicalHeight == 480
                case None => false
            }
        })

        // 5. scale change is observable
        let scaled = app.setWindowScaling(id, WindowScaleSettings(followSystem: false, zoom: 1.25))
        failures += check("scale-change", { => scaled })

        // 6. one semantic or accessibility check
        let semantics = app.semanticSnapshot(id)
        failures += check("semantics", { =>
            match (semantics) {
                case Some(tree) => !tree.nodes.isEmpty()
                case None => false
            }
        })

        // 7. clean shutdown: no session survives and the app reports closed
        let closedRequested = app.closeWindow(id)
        let _ = app.step()
        let closedAfter = app.isClosed()
        failures += check("clean-shutdown", { => closedRequested && closedAfter && app.sessionCount() == 0 })

        println("text-input=excluded: no IME session is asserted on this host")
    } catch (error: Exception) {
        println("WINDOW_EVIDENCE_FAIL runtime: ${error.message}")
        failures += 1
    } finally {
        try { app.close() } catch (_: Exception) { () }
    }

    if (failures != 0) {
        println("WINDOW_EVIDENCE_SUMMARY failures=${failures}")
        return 1
    }
    println("WINDOW_EVIDENCE_PASS")
    0
}

private func check(name: String, body: () -> Bool): Int64 {
    let ok = try {
        body()
    } catch (error: Exception) {
        println("WINDOW_EVIDENCE_FAIL ${name}: ${error.message}")
        false
    }
    if (ok) { println("WINDOW_EVIDENCE_OK ${name}") }
    if (ok) { 0 } else { 1 }
}
