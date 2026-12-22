package chui.text

import chui.core.{GraphemeIndex, UiContext}
import sdl.{Rect}
import std.collection.ArrayList

/** One measured visual row produced by TextArea soft wrapping. */
public struct TextAreaVisualLine {
    public let logicalLine: Int64
    public let startByte: Int64
    public let endByte: Int64
    public let width: Float32
    public let hardBreak: Bool

    public init(
        logicalLine!: Int64,
        startByte!: Int64,
        endByte!: Int64,
        width!: Float32,
        hardBreak!: Bool = false
    ) {
        this.logicalLine = logicalLine
        this.startByte = startByte
        this.endByte = endByte
        this.width = max(Float32(0.0), width)
        this.hardBreak = hardBreak
    }
}

internal class TextAreaWrapLayout {
    let typography: TextAreaTypography
    let text: String
    let width: Float32
    let lines: Array<TextAreaVisualLine>

    init(ctx: UiContext, text: String, width: Float32,
        typography!: TextAreaTypography = TextAreaTypography()) {
        this.typography = typography
        this.text = text
        this.width = max(Float32(1.0), width)
        let built = ArrayList<TextAreaVisualLine>()
        let boundaries = GraphemeIndex(text)
        var logicalStart: Int64 = 0
        var logicalLine: Int64 = 0
        while (logicalStart <= text.size) {
            let logicalEnd = lineEndAfterOrAt(text, logicalStart)
            let contentEnd = if (logicalEnd > logicalStart && logicalEnd < text.size &&
                text[logicalEnd - 1] == UInt8(13) && text[logicalEnd] == UInt8(10)) {
                logicalEnd - 1
            } else { logicalEnd }
            let hardBreak = logicalEnd < text.size
            if (logicalStart == contentEnd) {
                built.add(TextAreaVisualLine(logicalLine: logicalLine, startByte: logicalStart,
                    endByte: contentEnd, width: 0.0, hardBreak: hardBreak))
            } else {
                // Whole-line fast path: one measurement covers every row that fits, including
                // all ordinary short lines and code rows, without touching grapheme ordinals.
                let wholeWidth = textAreaWidth(ctx, text, logicalStart, contentEnd, typography)
                if (wholeWidth <= this.width) {
                    built.add(TextAreaVisualLine(logicalLine: logicalLine, startByte: logicalStart,
                        endByte: contentEnd, width: wholeWidth, hardBreak: hardBreak))
                } else {
                    // Over-wide line: binary search the longest grapheme-boundary prefix that fits
                    // (always at least one grapheme, matching the old linear scan's minimum).
                    let endOrdinal = boundaries.ordinalFloor(contentEnd)
                    var segmentStart = logicalStart
                    var segmentOrdinal = boundaries.ordinalFloor(logicalStart)
                    while (segmentStart < contentEnd) {
                        let firstOrdinal = segmentOrdinal + 1
                        let firstEnd = min(contentEnd, boundaries.boundary(firstOrdinal))
                        let firstWidth = textAreaWidth(ctx, text, segmentStart, firstEnd, typography)
                        var chosenOrdinal = firstOrdinal
                        var chosenEnd = firstEnd
                        var chosenWidth = firstWidth
                        if (firstWidth <= this.width && firstOrdinal < endOrdinal) {
                            var low = firstOrdinal
                            var lowWidth = firstWidth
                            var high = endOrdinal + 1
                            while (low + 1 < high) {
                                let mid = low + (high - low) / 2
                                let midEnd = min(contentEnd, boundaries.boundary(mid))
                                let midWidth = textAreaWidth(ctx, text, segmentStart, midEnd, typography)
                                if (midWidth <= this.width) {
                                    low = mid
                                    lowWidth = midWidth
                                } else {
                                    high = mid
                                }
                            }
                            chosenOrdinal = low
                            chosenEnd = min(contentEnd, boundaries.boundary(low))
                            chosenWidth = lowWidth
                        }
                        built.add(TextAreaVisualLine(logicalLine: logicalLine, startByte: segmentStart,
                            endByte: chosenEnd, width: chosenWidth,
                            hardBreak: hardBreak && chosenEnd == contentEnd))
                        segmentStart = chosenEnd
                        segmentOrdinal = chosenOrdinal
                    }
                }
            }
            if (logicalEnd >= text.size) { break }
            logicalStart = nextTextBoundary(text, logicalEnd)
            logicalLine += 1
        }
        this.lines = built.toArray()
    }

    func rowForOffset(offset: Int64): Int64 {
        if (lines.isEmpty()) { return 0 }
        let value = min(max(offset, Int64(0)), text.size)
        // First visual row whose endByte lies strictly after the byte offset.
        var low: Int64 = 0
        var high: Int64 = lines.size
        while (low < high) {
            let mid = low + (high - low) / 2
            if (lines[mid].endByte > value) { high = mid } else { low = mid + 1 }
        }
        if (low > 0 && lines[low - 1].endByte == value &&
            (low == lines.size || lines[low].startByte != value)) {
            return low - 1
        }
        if (low < lines.size) { return low }
        lines.size - 1
    }

    func caretX(ctx: UiContext, row: Int64, offset: Int64): Float32 {
        if (lines.isEmpty()) { return 0.0 }
        let line = lines[min(max(row, Int64(0)), lines.size - 1)]
        let end = min(max(offset, line.startByte), line.endByte)
        ctx.renderer.textWidth(text[line.startByte..end], pointSize: typography.pointSize, style: typography.style, font: typography.font)
    }

    func hit(ctx: UiContext, row: Int64, x: Float32): Int64 {
        if (lines.isEmpty()) { return 0 }
        let line = lines[min(max(row, Int64(0)), lines.size - 1)]
        if (line.startByte == line.endByte) { return line.endByte }
        let value = text[line.startByte..line.endByte]
        let index = GraphemeIndex(value)
        let total = index.count
        // First grapheme whose midpoint is right of x; widths grow with the prefix, so binary.
        var low: Int64 = 1
        var high: Int64 = total + 1
        while (low < high) {
            let mid = low + (high - low) / 2
            let midPrefixEnd = line.startByte + index.boundary(mid)
            let midWidth = ctx.renderer.textWidth(text[line.startByte..midPrefixEnd],
                pointSize: typography.pointSize, style: typography.style, font: typography.font)
            let previousWidth = ctx.renderer.textWidth(value[0..index.boundary(mid - 1)],
                pointSize: typography.pointSize, style: typography.style, font: typography.font)
            if (x < (previousWidth + midWidth) / 2.0) { high = mid } else { low = mid + 1 }
        }
        if (low > total) { return line.endByte }
        line.startByte + index.boundary(low - 1)
    }
}

/*
 * Bounded soft-wrap cache keyed by the display projection revision (text + IME preedit), the
 * clamped layout width, and the complete typography/environment key. Viewport resolution can
 * evaluate more than one width inside a single pass (with and without the scrollbar inset), so
 * a few recent entries are kept. A static frame reuses the rows measured during layout, and the
 * public visual-row queries share the same instance.
 */
internal class TextAreaWrapCache {
    private static let CAPACITY: Int64 = 4
    private var entries: ArrayList<WrapCacheEntry> = ArrayList<WrapCacheEntry>()
    private var builds: Int64 = 0

    func resolve(ctx: UiContext, text: String, width: Float32, revision: UInt64,
        typography: TextAreaTypography): TextAreaWrapLayout {
        let clampedWidth = max(Float32(1.0), width)
        let typographyKey = typography.key(ctx)
        for (i in 0..entries.size) {
            let entry = entries[i]
            if (entry.revision == revision && entry.width == clampedWidth &&
                entry.typography == typographyKey) {
                return entry.layout
            }
        }
        let layout = TextAreaWrapLayout(ctx, text, width, typography: typography)
        entries.add(WrapCacheEntry(revision, clampedWidth, typographyKey, layout))
        if (entries.size > CAPACITY) {
            // Evict the oldest width; the current revision's hot widths stay resident.
            entries.remove(at: 0)
        }
        builds += 1
        layout
    }

    func buildCount(): Int64 { builds }

    func resetBuildCount(): Unit { builds = 0 }
}

internal class WrapCacheEntry {
    let revision: UInt64
    let width: Float32
    let typography: String
    let layout: TextAreaWrapLayout

    init(revision: UInt64, width: Float32, typography: String, layout: TextAreaWrapLayout) {
        this.revision = revision
        this.width = width
        this.typography = typography
        this.layout = layout
    }
}

private func textAreaWidth(
    ctx: UiContext,
    text: String,
    start: Int64,
    end: Int64,
    typography: TextAreaTypography
): Float32 {
    ctx.renderer.textWidth(text[start..end], pointSize: typography.pointSize,
        style: typography.style, font: typography.font)
}

internal func drawWrappedTextArea(
    ctx: UiContext,
    viewport: Rect,
    text: String,
    layout: TextAreaWrapLayout,
    scroll: Float32,
    cursor: Int64,
    selectionStart: Int64,
    selectionEnd: Int64,
    decorations: Array<TextAreaDecorationRun>,
    composition: TextAreaDisplayProjection,
    focused: Bool,
    editable: Bool
): Unit {
    let typography = layout.typography
    let first = max(Int64(0), Int64(scroll / typography.rowHeight))
    let last = min(layout.lines.size, first + Int64(viewport.h / typography.rowHeight) + 2)
    for (row in first..last) {
        let line = layout.lines[row]
        let y = viewport.y + Float32(row) * typography.rowHeight - scroll
        if (focused && selectionStart < selectionEnd) {
            let left = max(selectionStart, line.startByte)
            let right = min(selectionEnd, line.endByte)
            if (left < right) {
                let x = viewport.x + ctx.renderer.textWidth(text[line.startByte..left], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                let endX = viewport.x + ctx.renderer.textWidth(text[line.startByte..right], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                ctx.renderer.fill(Rect(x, y, endX - x, typography.rowHeight), ctx.theme.accent.withAlpha(115))
            }
        }
        var current = line.startByte
        for (run in decorations) {
            if (run.endByte <= line.startByte || run.startByte >= line.endByte) { continue }
            let a = max(line.startByte, run.startByte)
            let b = min(line.endByte, run.endByte)
            if (current < a) {
                ctx.renderer.text(text[current..a], viewport.x +
                    ctx.renderer.textWidth(text[line.startByte..current], pointSize: typography.pointSize, style: typography.style, font: typography.font), y,
                    ctx.theme.text, pointSize: typography.pointSize, style: typography.style, font: typography.font)
            }
            let foreground = match (run.style.foreground) {
                case Some(color) => color
                case None => ctx.theme.text
            }
            match (run.style.background) {
                case Some(color) =>
                    let x = viewport.x + ctx.renderer.textWidth(text[line.startByte..a], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                    let width = ctx.renderer.textWidth(text[a..b], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                    if (width > 0.0) { ctx.renderer.fill(Rect(x, y, width, typography.rowHeight), color) }
                case None => ()
            }
            drawTextAreaSlice(ctx, viewport, text, line.startByte, a, b, y, foreground,
                run.style.underline, run.style.underlineShape, 0.0, typography: typography)
            current = b
        }
        if (current < line.endByte || line.startByte == line.endByte) {
            ctx.renderer.text(text[current..line.endByte], viewport.x +
                ctx.renderer.textWidth(text[line.startByte..current], pointSize: typography.pointSize, style: typography.style, font: typography.font), y,
                ctx.theme.text, pointSize: typography.pointSize, style: typography.style, font: typography.font)
        }
        if (focused && composition.active) {
            let a = max(line.startByte, composition.preeditStart)
            let b = min(line.endByte, composition.preeditEnd)
            if (a < b) {
                let x = viewport.x + ctx.renderer.textWidth(text[line.startByte..a], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                let width = ctx.renderer.textWidth(text[a..b], pointSize: typography.pointSize, style: typography.style, font: typography.font)
                drawTextAreaUnderline(ctx, x, y + typography.rowHeight - 1.0, width,
                    ctx.theme.accent, TextAreaUnderlineShape.Straight)
            }
        }
    }
    if (focused) {
        ctx.requestFrame()
        let row = layout.rowForOffset(cursor)
        let x = viewport.x + layout.caretX(ctx, row, cursor)
        let y = viewport.y + Float32(row) * typography.rowHeight - scroll
        let caret = textAreaCaretRect(ctx, x, y, typography: typography)
        if (caret.right() >= viewport.x && caret.x <= viewport.right() &&
            caret.bottom() >= viewport.y && caret.y <= viewport.bottom()) {
            if (editable) { ctx.setTextInputAnchor(caret) }
            if (textCursorVisible(ctx)) { ctx.renderer.fill(caret, ctx.theme.accent) }
        }
    }
}
