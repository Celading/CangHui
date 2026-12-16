package canghui_mobile_frame_scenes

import std.env.getCommandLine
import chui.*
import chui.core.{MobileWidgetRuntime, PresentedCountSource, presentedCountSourceName}

/*
 * Device-free scheduling replay of four shared scenes.
 *
 * The replay does not claim device presentation: every scenario reports what the framework
 * knows (demand reasons, skip decisions, retained-scene key) and leaves the presented count
 * `unverified` because no host display link or Metal drawable is involved.
 */

private func esc(value: String): String {
    let out = StringBuilder()
    for (r in value.toRuneArray()) {
        if (r == r'"') { out.append("\\\"") }
        else if (r == r'\\') { out.append("\\\\") }
        else { out.append(r.toString()) }
    }
    out.toString()
}

private func namesJson(names: Array<String>): String {
    let out = StringBuilder()
    out.append("[")
    var i = 0
    while (i < names.size) {
        if (i > 0) { out.append(",") }
        out.append("\"" + esc(names[i]) + "\"")
        i += 1
    }
    out.append("]")
    out.toString()
}

private class FrameTicker <: Widget {
    // A widget instance is rebuilt every frame by MobileWidgetRuntime, so the tick counter
    // must live in State, not in an instance field.
    private let onFrame: () -> Unit
    private let seen: State<Int64>
    private let stopAfter: Int64

    init(onFrame: () -> Unit, seen: State<Int64>, stopAfter: Int64) {
        this.onFrame = onFrame
        this.seen = seen
        this.stopAfter = stopAfter
        emit(this)
    }

    public func measure(_: UiContext, available: Size): Size { available }
    public func layout(_: UiContext, _: Rect): Unit {}
    public func draw(_: UiContext): Unit {}

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        match (event) {
            case UiEvent.Frame(_) =>
                if (seen.value < stopAfter) {
                    seen.value += 1
                    onFrame()
                    ctx.requestFrame(FrameDemand.Animation)
                }
                true
            case _ => false
        }
    }
}

private func staticCover(runtime: MobileWidgetRuntime, report: StringBuilder): Unit {
    // Static cover: the whole scene is one retained static layer with no dynamic sheet.
    runtime.setRetainedScene(
        MobileSceneCacheKey(390.0, 844.0, theme: "light", sourceGeneration: 1,
            lyricLayoutRevision: "cover", lyricContentRevision: "cover-sha",
            translationRevision: "none", clipIdentity: "cover", transformIdentity: "identity"),
        {=> Spacer()},
        {ctx =>
            ctx.renderer.fill(Rect(0.0, 0.0, 390.0, 300.0), Color.rgb(36, 60, 96))
            ctx.renderer.textCenter("Static cover", Rect(0.0, 120.0, 390.0, 60.0),
                Color.rgb(245, 245, 245), pointSize: 28.0)
        },
        {ctx => ctx.renderer.text("0:00", 16.0, 800.0, Color.rgb(40, 40, 40), pointSize: 12.0)},
        persistent: true)
    let first = runtime.renderReport(390.0, 844.0)
    let receipt = runtime.retainedSceneReceipt()
    let idle = !runtime.needsFrameAt(UInt64(16))
    let demandMask = runtime.takeFrameDemandMask()
    report.append("{\"scenario\":\"static_cover\",\"first_ok\":" +
        (if (first.contains("\"ok\":true")) { "true" } else { "false" }) +
        ",\"retained_status\":\"" + esc(mobileSceneCacheStatusName(receipt.status)) +
        "\",\"idle_after_first\":" + (if (idle) { "true" } else { "false" }) +
        ",\"skip_reason\":\"" + (if (idle) { "skipped_no_request" } else { "none" }) +
        "\",\"demand\":" + namesJson(frameDemandNames(demandMask)) + "}")
}

private func scrollList(runtime: MobileWidgetRuntime, report: StringBuilder): Unit {
    let scrolled = State<Float32>(0.0)
    runtime.setBody({=>
        ScrollView(key: "shared-list") {
            VStack(spacing: 8.vp, flexible: false) {
                for (i in 0..40) {
                    Label("Row ${i + 1}").height(36.0)
                }
            }.hug()
        }.scrollState(scrolled).dragToScroll()
    })
    let first = runtime.renderReport(390.0, 500.0)
    // Drag upward: press on the list, move far enough to lock the pan axis, release.
    let _ = runtime.pointerDown(180.0, 320.0)
    let _ = runtime.pointerMove(180.0, 200.0)
    let _ = runtime.pointerMove(180.0, 120.0)
    let _ = runtime.pointerUp(180.0, 120.0)
    let touched = runtime.needsFrameAt(UInt64(16))
    let _ = runtime.renderReport(390.0, 500.0)
    let after = runtime.needsFrameAt(UInt64(32))
    let mask = runtime.takeFrameDemandMask()
    report.append("{\"scenario\":\"scroll_list\",\"first_ok\":" +
        (if (first.contains("\"ok\":true")) { "true" } else { "false" }) +
        ",\"offset_after_drag\":" + scrolled.value.toString() +
        ",\"frame_needed_after_touch\":" + (if (touched) { "true" } else { "false" }) +
        ",\"frame_needed_after_settle\":" + (if (after) { "true" } else { "false" }) +
        ",\"demand\":" + namesJson(frameDemandNames(mask)) +
        ",\"drag_release_momentum\":\"not-implemented-in-framework\"}")
}

private func mutatingRow(runtime: MobileWidgetRuntime, report: StringBuilder): Unit {
    let phase = State<Int64>(0)
    let updates = State<Int64>(0)
    let seen = State<Int64>(0)
    runtime.setBody({=>
        VStack(spacing: 8.vp) {
            FrameTicker({=>
                phase.value += 1
                updates.value += 1
            }, seen, 12)
            Label("Active row ${phase.value}")
                .fontSize(18.0)
            Label("theme=${if (phase.value % 2 == 0) { "a" } else { "b" }}")
                .muted()
        }.padding(16.vp)
    })
    var renders = 0
    while (renders < 30) {
        if (!runtime.needsFrameAt(UInt64(renders) * UInt64(16))) { break }
        let _ = runtime.renderReport(390.0, 300.0)
        renders += 1
    }
    let idle = !runtime.needsFrameAt(UInt64(renders) * UInt64(16))
    report.append("{\"scenario\":\"mutating_row\",\"renders\":" + renders.toString() +
        ",\"state_updates\":" + updates.value.toString() +
        ",\"idle_when_settled\":" + (if (idle) { "true" } else { "false" }) +
        ",\"demand\":" + namesJson(frameDemandNames(runtime.takeFrameDemandMask())) + "}")
}

private func modalOverlay(runtime: MobileWidgetRuntime, report: StringBuilder): Unit {
    let shown = State<Bool>(true)
    let clicks = State<Int64>(0)
    runtime.setBody({=>
        VStack {
            Button("Open", {=> clicks.value += 1}).key("open")
            Button("Background", {=> clicks.value += 100}).key("background")
            Modal(shown, onDismiss: {=> shown.value = false}) {
                VStack(spacing: 8.vp) {
                    Label("Dialog title")
                    Button("Close", {=> shown.value = false}).key("close")
                }.padding(12.vp)
            }
        }.padding(20.vp)
    })
    let first = runtime.renderReport(390.0, 844.0)
    // Wait for the entrance animation to settle.
    var settle = 0
    while (settle < 30 && runtime.needsFrameAt(UInt64(16) * UInt64(settle + 1))) {
        let _ = runtime.renderReport(390.0, 844.0)
        settle += 1
    }
    let afterEntrance = runtime.renderReport(390.0, 844.0)
    let hasOverlay = afterEntrance.contains("Dialog title")
    // A press on the backdrop dismisses the dialog and must not reach the tree beneath.
    let backdrop = runtime.pointerDown(5.0, 5.0)
    let _ = runtime.pointerUp(5.0, 5.0)
    let _ = runtime.renderReport(390.0, 844.0)
    let afterDismiss = runtime.needsFrameAt(UInt64(16) * UInt64(settle + 30))
    report.append("{\"scenario\":\"modal_overlay\",\"first_ok\":" +
        (if (first.contains("\"ok\":true")) { "true" } else { "false" }) +
        ",\"entrance_frames\":" + settle.toString() +
        ",\"overlay_rendered\":" + (if (hasOverlay) { "true" } else { "false" }) +
        ",\"backdrop_press_consumed\":" + (if (backdrop) { "true" } else { "false" }) +
        ",\"tree_clicks\":" + clicks.value.toString() +
        ",\"frame_needed_after_dismiss\":" + (if (afterDismiss) { "true" } else { "false" }) + "}")
}

main(): Int64 {
    let args = getCommandLine()
    let verbose = args.contains("--verbose")
    let runtime = MobileWidgetRuntime()
    runtime.enableSchedulingDiagnostics(maxEntries: 64)
    let report = StringBuilder()
    report.append("{\"protocol\":\"canghui.mobile-frame-scenes.v0\",\"presented_source\":\"" +
        presentedCountSourceName(PresentedCountSource.Unverified) + "\",\"scenarios\":[")
    staticCover(runtime, report)
    report.append(",")
    scrollList(runtime, report)
    report.append(",")
    mutatingRow(runtime, report)
    report.append(",")
    modalOverlay(runtime, report)
    report.append("],\"schedule_entries\":" + runtime.schedulingDiagnosticsCount().toString() + "}")
    println(report.toString())
    if (verbose) {
        for (entry in runtime.schedulingDiagnosticsSnapshot()) {
            println(entry.describe())
        }
    }
    0
}
