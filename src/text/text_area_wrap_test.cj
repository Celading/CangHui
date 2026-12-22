package chui.text

import chui.core.{GraphemeIndex, ScrollBarStyle, ScrollBarVisibility, ScrollOptions, State, Theme, UiContext}
import sdl.{Key, Rect, Renderer, UiEvent}

@Test
func textAreaSoftWrapProjectsMixedRowsWithoutChangingBoundText(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    let source = "abc你😀defghijkl\n中文，标点"
    let value = State<String>(source)
    let area = TextArea(value, key: "soft-wrap-contract", wrapMode: TextAreaWrapMode.SoftWrap)
    let rows = area.visualLines(ctx, 34.0)
    @Expect(rows.size > 2)
    @Expect(rows[0].logicalLine, Int64(0))
    @Expect(rows[rows.size - 1].logicalLine, Int64(1))
    @Expect(rows[0].startByte, Int64(0))
    @Expect(rows[rows.size - 1].endByte, source.size)
    @Expect(value.value, source)
}

@Test
func textAreaSoftWrapMapsSecondVisualRowToOriginalByteRange(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    let value = State<String>("abcdefghijklmno")
    let area = TextArea(value, key: "soft-wrap-hit", wrapMode: TextAreaWrapMode.SoftWrap)
    let rows = area.visualLines(ctx, 30.0)
    @Expect(rows.size >= 2)
    let second = rows[1]
    let offset = area.visualOffsetForPoint(ctx, 1, 1.0, 30.0)
    @Expect(offset >= second.startByte && offset <= second.endByte)
    @Expect(area.visualLineForOffset(ctx, second.startByte, 30.0), Int64(1))
}

@Test
func textAreaSoftWrapDrawAndVerticalNavigationKeepCaretInVisualRows(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    let cursor = State<Int64>(0)
    let anchor = State<Int64>(0)
    let value = State<String>("abcdefghijklmno")
    let area = TextArea(value, key: "soft-wrap-navigation", cursor: Some(cursor), anchor: Some(anchor),
        wrapMode: TextAreaWrapMode.SoftWrap)
    area.layout(ctx, Rect(0.0, 0.0, 80.0, 72.0))
    ctx.focus("soft-wrap-navigation")
    area.draw(ctx)
    @Expect(area.handle(ctx, UiEvent.KeyDown(Key.Down, false)))
    @Expect(cursor.value > 0)
    @Expect(value.value, "abcdefghijklmno")
    @Expect(anchor.value, cursor.value)
}

@Test
func textAreaSoftWrapKeepsClustersAndModeSwitchSelection(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    let source = "e\u{301}👩\u{200D}💻🇨🇳中文\n尾行"
    let value = State<String>(source)
    let cursor = State<Int64>(source.size)
    let anchor = State<Int64>(0)
    let area = TextArea(value, key: "soft-wrap-clusters", cursor: Some(cursor), anchor: Some(anchor))
    area.wrapMode(TextAreaWrapMode.SoftWrap)
    let boundaries = GraphemeIndex(source)
    for (row in area.visualLines(ctx, 1.0)) {
        @Expect(boundaries.floor(row.startByte), row.startByte)
        @Expect(boundaries.floor(row.endByte), row.endByte)
    }
    area.wrapMode(TextAreaWrapMode.NoWrap)
    area.wrapMode(TextAreaWrapMode.SoftWrap)
    @Expect(value.value, source)
    @Expect(cursor.value, source.size)
    @Expect(anchor.value, Int64(0))
}

@Test
func textAreaSoftWrapStaticFramesReuseOneLayout(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    let value = State<String>("abcdefghijklmnopqrstuvwxyz中文混排的一行很长长文本用于折行\n第二行短")
    let area = TextArea(value, key: "soft-wrap-cache", wrapMode: TextAreaWrapMode.SoftWrap)
    area.scrollOptions(ScrollOptions.web(bar: ScrollBarStyle(visibility: ScrollBarVisibility.Hidden)))
    area.layout(ctx, Rect(0.0, 0.0, 120.0, 800.0))
    area.resetWrapBuildCount()
    for (_ in 0..60) {
        area.layout(ctx, Rect(0.0, 0.0, 120.0, 800.0))
        area.draw(ctx)
    }
    // Static frames reuse the layout that layout() converged; no rebuild across 60 frames.
    @Expect(area.wrapBuildCount(), Int64(0))
    // The public query at the measured viewport width (120 - 2*8 inset) shares that same layout.
    let first = area.visualLines(ctx, 104.0)
    @Expect(first.size >= 3)
    @Expect(area.wrapBuildCount(), Int64(0))
    // A width change rebuilds exactly once; the public query reuses that same instance.
    let second = area.visualLines(ctx, 60.0)
    @Expect(second.size > first.size)
    @Expect(area.wrapBuildCount(), Int64(1))
    @Expect(area.visualLines(ctx, 60.0).size, second.size)
    @Expect(area.wrapBuildCount(), Int64(1))
    // A text edit bumps the display revision and rebuilds once on the next query.
    value.value = value.value + "!"
    let _ = area.visualLines(ctx, 60.0)
    @Expect(area.wrapBuildCount(), Int64(2))
}

@Test
func textAreaSoftWrapLongLinesBinarySplitRowsContiguously(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    // Over-wide CJK+Emoji line exercises the binary split path instead of the whole-line fast path.
    let longLine = "中文折行测试😀中文折行测试😀中文折行测试😀中文折行测试😀"
    let source = longLine + "\n短行"
    let layout = TextAreaWrapLayout(ctx, source, 60.0)
    @Expect(layout.lines.size > 2)
    var previousEnd: Int64 = 0
    var previousLogical: Int64 = -1
    for (row in layout.lines) {
        if (row.logicalLine == previousLogical) {
            // Wrapped rows of one logical line are byte-contiguous.
            @Expect(row.startByte, previousEnd)
        } else {
            // A new logical line starts after the previous line's newline byte(s).
            @Expect(row.startByte >= previousEnd, true)
        }
        @Expect(row.width <= 60.0 || row.startByte == row.endByte, true)
        @Expect(row.logicalLine >= previousLogical, true)
        previousEnd = row.endByte
        previousLogical = row.logicalLine
    }
    @Expect(previousEnd, source.size)
    // Byte offsets still map back to the visual row that covers them, and hit() stays inside it.
    for (i in 0..layout.lines.size) {
        let row = layout.lines[i]
        if (row.startByte == row.endByte) { continue }
        @Expect(layout.rowForOffset(row.startByte), i)
        let hitOffset = layout.hit(ctx, i, 1.0)
        @Expect(hitOffset >= row.startByte && hitOffset <= row.endByte, true)
    }
}
@Test
func textAreaSoftWrapVisibleScrollBarResolvesInsetWidthsFromCache(): Unit {
    let ctx = UiContext(Renderer.recordingHeadless(), Theme.light())
    // Long enough to overflow vertically so the scrollbar lane participates in viewport resolution.
    var sb = StringBuilder()
    for (i in 0..40) { sb.append("第" + i.toString() + "行内容比较长需要折行处理的一段文本\n") }
    let value = State<String>(sb.toString())
    let area = TextArea(value, key: "soft-wrap-inset-cache", wrapMode: TextAreaWrapMode.SoftWrap)
    area.scrollOptions(ScrollOptions.web(bar: ScrollBarStyle(), contentInset: 10.0))
    area.layout(ctx, Rect(0.0, 0.0, 160.0, 120.0))
    area.resetWrapBuildCount()
    for (_ in 0..30) {
        area.layout(ctx, Rect(0.0, 0.0, 160.0, 120.0))
        area.draw(ctx)
    }
    // Both widths evaluated by the viewport loop stay cached: no rebuild on later static frames.
    @Expect(area.wrapBuildCount(), Int64(0))
}
