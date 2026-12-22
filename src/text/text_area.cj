package chui.text

import sdl.{Color, FontSizes, Key, MouseButton, Pen, Point, Rect, Size, TextCompositionEvent,
    TextCompositionPhase, UiEvent}
import sdl.input.Clipboard
import chui.core.{Bindable, ControlSemantics, CUI_SMALL_H, CursorShape, HScrollBar, ScrollBar, ScrollMotion,
    ScrollOptions, SemanticActionKind, SemanticTextGeometry, maxScrollOffset, Observable, State, UiContext, Widget, Length, advanceScrollMotion,
    applyWheelScroll, cancelScrollMotion, claimHoverIfInside, clampScrollOffset, ScrollMetrics, scrollBarContentInset,
    drawSurface, emit, localState, recordControlSemantics, registerFocusable,
    resolveControlKey}

// SDL reports letter keys as their uppercase ASCII code (see the Ctrl+letter shortcuts).
private let AREA_LETTER_A: UInt8 = 65
private let AREA_LETTER_C: UInt8 = 67
private let AREA_LETTER_V: UInt8 = 86
private let AREA_LETTER_X: UInt8 = 88
private let AREA_LETTER_Y: UInt8 = 89
private let AREA_LETTER_Z: UInt8 = 90

/** Controls whether a TextArea paints its ordinary field surface. */
public enum TextAreaChrome {
    | Field
    | None
}

/** Controls how logical lines map to visual rows. */
public enum TextAreaWrapMode {
    | NoWrap
    | SoftWrap
}

/** A non-durable IME preedit transaction owned by one editor identity. */
public struct TextCompositionSnapshot {
    public let active: Bool
    public let preedit: String
    /** Selected/caret range inside `preedit`, counted in UTF-8 characters. */
    public let selectionStart: Int64
    public let selectionLength: Int64
    /** Half-open exact UTF-8 byte range in the durable document. */
    public let replacementStartByte: Int64
    public let replacementEndByte: Int64
    public let documentRevision: UInt64
    public let generation: UInt64

    public init(
        active!: Bool = false,
        preedit!: String = "",
        selectionStart!: Int64 = 0,
        selectionLength!: Int64 = 0,
        replacementStartByte!: Int64 = 0,
        replacementEndByte!: Int64 = 0,
        documentRevision!: UInt64 = UInt64(0),
        generation!: UInt64 = UInt64(0)
    ) {
        this.active = active
        this.preedit = preedit
        this.selectionStart = max(Int64(0), selectionStart)
        this.selectionLength = max(Int64(0), selectionLength)
        this.replacementStartByte = max(Int64(0), replacementStartByte)
        this.replacementEndByte = max(this.replacementStartByte, replacementEndByte)
        this.documentRevision = documentRevision
        this.generation = generation
    }
}

private let TEXT_AREA_CARET_RESERVE: Float32 = 2.0

/*
 * Caches a document's line split so scrolling does not re-split the whole text every frame. Keyed
 * by the text's revision: an edit bumps the revision (see Observable.revision), which refreshes the
 * split on next access, so the cache never serves stale lines. Splitting is already the fast
 * primitive here (stdlib split beats a hand-rolled byte scan), so the win is not re-doing it.
 */
class TextLineCache {
    private var cachedRevision: UInt64 = 0
    private var cachedLines: Array<String> = []
    private var hasValue = false
    private var cachedWidthRevision: UInt64 = 0
    private var cachedEnvironment = ""
    private var cachedMaxWidth: Float32 = 0.0
    private var hasWidth = false

    func lines(text: String, revision: UInt64): Array<String> {
        if (!hasValue || revision != cachedRevision) {
            cachedLines = text.split("\n")
            cachedRevision = revision
            hasValue = true
        }
        cachedLines
    }

    /*
     * Measures logical lines only when document or complete typography/environment identity changes.
     */
    func maxLineWidth(ctx: UiContext, lines: Array<String>, revision: UInt64, typography: TextAreaTypography): Float32 {
        let environment = typography.key(ctx)
        if (!hasWidth || revision != cachedWidthRevision || environment != cachedEnvironment) {
            var widest: Float32 = 0.0
            for (line in lines) {
                widest = max(widest, ctx.renderer.textWidth(line, pointSize: typography.pointSize,
                    style: typography.style, font: typography.font))
            }
            cachedMaxWidth = widest + TEXT_AREA_CARET_RESERVE
            cachedWidthRevision = revision
            cachedEnvironment = environment
            hasWidth = true
        }
        cachedMaxWidth
    }
}

/*
 * A no-wrap multi-line text editor bound to a `Bindable<String>`, with dual-axis scrolling.
 * As in `TextField`, the caret and selection anchor are BYTE offsets into the UTF-8 text; an owner
 * that moves the cursor from outside (loading a file, a programmatic paste) must move the anchor with
 * it, or the next keystroke replaces a selection the user never made. The document's line split is
 * cached by the text's revision; the widest line is cached by revision and font metrics, so
 * scrolling neither re-splits nor re-measures the whole document every frame.
 * `editable: false` preserves focus, selection and copying while preventing edits.
 */
public class TextArea <: Widget {
    private let id: String
    private let text: Bindable<String>
    private var scrollStateValue: State<Float32>
    private var horizontalScrollStateValue: State<Float32>
    private var cursorStateValue: State<Int64>
    private var anchorStateValue: State<Int64>
    private var compositionStateValue: State<TextCompositionSnapshot>
    private var isEditable: Bool
    private var semanticLabel: String
    private var chromeMode: TextAreaChrome
    private var wrapModeValue: TextAreaWrapMode
    private var showsVerticalScrollBar = true
    private var resolvedTextViewport = Rect.zero()
    private var resolvedWrap: ?TextAreaWrapLayout = None
    private var resolvedContentWidth: Float32 = 0.0
    private var resolvedContentHeight: Float32 = 0.0
    private var layoutMetrics = ScrollMetrics(Rect.zero(), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    private var verticalBarAdmitted = false
    private var horizontalBarAdmitted = false
    private var showsHorizontalScrollBar = true
    private let scrollBar: ScrollBar
    private let hScrollBar: HScrollBar
    private let scrollMotion: ScrollMotion
    private let horizontalScrollMotion: ScrollMotion
    private var scrollPolicy = ScrollOptions.web()
    private let history: UndoHistory
    private let boundaryCache: TextBoundaryCache
    private let lineCache: TextLineCache
    private let wrapCache: TextAreaWrapCache
    private let displayCache: TextAreaDisplayCache
    private let nativeCache: TextAreaNativeCache
    private let lastObservedDisplay: State<UInt64>
    private let decorationCache: TextAreaDecorationCache
    private var decorationSource: ?Observable<TextAreaDecorationSnapshot>
    private var autofocusRequested = false
    private let autofocusDone: State<Bool>
    private let lastObservedCursor: State<Int64>
    private let lastObservedViewport: State<Size>
    private let lastObservedNativeLayout: State<String>
    private var frame = Rect.zero()
    private var activeTypography = TextAreaTypography()
    private var typographyInputKey = ""
    private var requestedLineHeight: ?Length = None

    public init(
        text: Bindable<String>,
        key!: ?String = None,
        scroll!: ?State<Float32> = None,
        horizontalScroll!: ?State<Float32> = None,
        cursor!: ?State<Int64> = None,
        anchor!: ?State<Int64> = None,
        composition!: ?State<TextCompositionSnapshot> = None,
        editable!: Bool = true,
        chrome!: TextAreaChrome = TextAreaChrome.Field,
        wrapMode!: TextAreaWrapMode = TextAreaWrapMode.NoWrap,
        decorations!: ?Observable<TextAreaDecorationSnapshot> = None
    ) {
        let ident = resolveControlKey(key, "TextArea")
        this.id = ident
        this.text = text
        this.boundaryCache = localState<TextBoundaryCache>("TextArea:${ident}:graphemes") {TextBoundaryCache()}.value
        let initialScroll = match (scroll) {
            case Some(value) => value
            case None => localState<Float32>("TextArea:${ident}:scroll") {0.0}
        }
        this.scrollStateValue = initialScroll
        let initialHorizontalScroll = match (horizontalScroll) {
            case Some(value) => value
            case None => localState<Float32>("TextArea:${ident}:horizontal-scroll") {0.0}
        }
        this.horizontalScrollStateValue = initialHorizontalScroll
        this.cursorStateValue = match (cursor) {
            case Some(value) => value
            case None => localState<Int64>("TextArea:${ident}:cursor") {text.value.size}
        }
        // The anchor starts collapsed on the caret so no phantom selection appears. A caller
        // that owns the cursor and moves it from outside (loading a file, a programmatic
        // paste) must own the anchor too and move both together — otherwise the stale anchor
        // spans a selection the user never made, and the next keystroke replaces it.
        let caretStart = cursorStateValue.value
        this.anchorStateValue = match (anchor) {
            case Some(value) => value
            case None => localState<Int64>("TextArea:${ident}:anchor") {caretStart}
        }
        this.compositionStateValue = match (composition) {
            case Some(value) => value
            case None => localState<TextCompositionSnapshot>("TextArea:${ident}:composition") {
                TextCompositionSnapshot()
            }
        }
        this.isEditable = editable
        this.semanticLabel = ""
        this.chromeMode = chrome
        this.wrapModeValue = wrapMode
        this.scrollBar = ScrollBar("TextArea:${ident}:thumb")
        this.hScrollBar = HScrollBar("TextArea:${ident}:horizontal-thumb")
        this.scrollMotion = localState<ScrollMotion>("TextArea:${ident}:scroll-motion") {
            ScrollMotion(initialScroll.value)
        }.value
        this.horizontalScrollMotion = localState<ScrollMotion>("TextArea:${ident}:horizontal-scroll-motion") {
            ScrollMotion(initialHorizontalScroll.value)
        }.value
        this.history = localState<UndoHistory>("TextArea:${ident}:history") {UndoHistory()}.value
        this.lineCache = localState<TextLineCache>("TextArea:${ident}:lines") {TextLineCache()}.value
        this.wrapCache = localState<TextAreaWrapCache>("TextArea:${ident}:wrap") {TextAreaWrapCache()}.value
        this.decorationCache = localState<TextAreaDecorationCache>("TextArea:${ident}:decorations") {
            TextAreaDecorationCache()
        }.value
        this.decorationSource = decorations
        this.displayCache = localState<TextAreaDisplayCache>("TextArea:${ident}:display") {
            TextAreaDisplayCache()
        }.value
        this.lastObservedDisplay = localState<UInt64>("TextArea:${ident}:last-observed-display") {UInt64(0)}
        this.nativeCache = localState<TextAreaNativeCache>("TextArea:${ident}:native-display") {
            TextAreaNativeCache()
        }.value
        this.autofocusDone = localState<Bool>("TextArea:${ident}:autofocused") {false}
        this.lastObservedCursor = localState<Int64>("TextArea:${ident}:last-observed-cursor") {-1}
        this.lastObservedViewport = localState<Size>("TextArea:${ident}:last-observed-viewport") {
            Size(-1.0, -1.0)
        }
        this.lastObservedNativeLayout = localState<String>("TextArea:${ident}:last-native-layout") { "" }
        // Reading/selecting is available even when mutation is forbidden.
        registerFocusable(ident)
        emit(this)
    }

    /** Selects smooth/immediate wheel motion, wheel step, duration and easing. */
    public func scrollOptions(value: ScrollOptions): TextArea {
        scrollPolicy = value
        scrollBar.configure(value.bar, hoverOwner: id)
        hScrollBar.configure(value.bar, hoverOwner: id)
        this
    }

    /** Selects ordinary field chrome or a chrome-free surface for embedded editor parts. */
    public func chrome(value: TextAreaChrome): TextArea {
        chromeMode = value
        this
    }

    /** Uses an externally owned horizontal offset, enabling restoration and editor coordination. */
    public func horizontalScrollState(value: State<Float32>): TextArea {
        horizontalScrollStateValue = value
        this
    }

    /** Selects the logical-line layout contract without changing bound text. */
    public func wrapMode(value: TextAreaWrapMode): TextArea {
        wrapModeValue = value
        this
    }

    /** Sets the minimum row pitch; actual font height remains the lower bound. */
    public func lineHeight(value: Length): TextArea {
        requestedLineHeight = Some(value)
        this
    }

    private func refreshTypography(ctx: UiContext): Unit {
        let environment = ctx.typographyEnvironment()
        let point = match (environment.fontSize) {
            case Some(value) => max(1.0, ctx.resolve(value))
            case None => FontSizes.BODY
        }
        let height: Float32 = match (requestedLineHeight) { case Some(value) => ctx.resolve(value) case None => CUI_SMALL_H }
        let key = "${point}|${environment.resolvedFontStyle().ttfFlags()}|${environment.fontFamily}|${height}|" +
            ctx.renderer.textLayoutEnvironmentKey(font: environment.fontFamily)
        if (key != typographyInputKey) {
            activeTypography = resolveTextAreaTypography(ctx, rowHeight: requestedLineHeight)
            typographyInputKey = key
        }
    }

    /** Returns the measured visual rows for the current displayed text. */
    public func visualLines(ctx: UiContext, width: Float32): Array<TextAreaVisualLine> {
        refreshTypography(ctx)
        resolveWrapLayout(ctx, width).lines
    }

    /** Maps a displayed byte offset to its measured visual row. */
    public func visualLineForOffset(ctx: UiContext, offset: Int64, width: Float32): Int64 {
        refreshTypography(ctx)
        resolveWrapLayout(ctx, width).rowForOffset(offset)
    }

    /** Maps a visual row and x position back to a displayed byte offset. */
    public func visualOffsetForPoint(ctx: UiContext, row: Int64, x: Float32, width: Float32): Int64 {
        refreshTypography(ctx)
        resolveWrapLayout(ctx, width).hit(ctx, row, x)
    }

    /** Shows or hides the vertical indicator without disabling vertical scrolling. */
    public func verticalScrollBar(visible: Bool): TextArea {
        showsVerticalScrollBar = visible
        this
    }

    /** Shows or hides the horizontal indicator without disabling horizontal scrolling. */
    public func horizontalScrollBar(visible: Bool): TextArea {
        showsHorizontalScrollBar = visible
        this
    }

    /** Applies immutable, revision-bound paint decorations without taking text/edit ownership. */
    public func decorations(value: Observable<TextAreaDecorationSnapshot>): TextArea {
        decorationSource = Some(value)
        this
    }

    /** Overrides the semantic name without changing the rendered document. */
    public func accessibilityLabel(value: String): TextArea {
        semanticLabel = value
        this
    }

    /** Claims keyboard focus once, including a read-only document selected for reading. */
    public func autofocus(): TextArea {
        autofocusRequested = true
        this
    }

    /** Reverts the last edit group; also bound to Ctrl+Z. */
    public func undo(): Unit {
        if (!isEditable) { return }
        clearComposition()
        match (history.undo(snapshot())) {
            case Some(state) => applySnapshot(state)
            case None => ()
        }
    }

    /** Reapplies the last undone edit; also bound to Ctrl+Y / Ctrl+Shift+Z. */
    public func redo(): Unit {
        if (!isEditable) { return }
        clearComposition()
        match (history.redo(snapshot())) {
            case Some(state) => applySnapshot(state)
            case None => ()
        }
    }

    public func measure(_: UiContext, available: Size): Size {
        Size(available.w, available.h)
    }

    public func layout(ctx: UiContext, rect: Rect): Unit {
        refreshTypography(ctx)
        frame = rect
        resolvedTextViewport = resolveTextViewport(ctx)
        advanceScrollMotion(ctx, scrollMotion, scrollStateValue, resolvedContentHeight,
            resolvedTextViewport.h, scrollPolicy)
        advanceScrollMotion(ctx, horizontalScrollMotion, horizontalScrollStateValue,
            resolvedContentWidth, resolvedTextViewport.w, scrollPolicy)
        recordLayoutMetrics()
    }

    /** Last completed layout/draw snapshot; reading does not perform layout or invoke callbacks. */
    public func metrics(): ScrollMetrics { layoutMetrics }

    private func recordLayoutMetrics(): Unit {
        let base = textViewport(frame)
        layoutMetrics = ScrollMetrics(resolvedTextViewport, resolvedContentWidth, resolvedContentHeight,
            horizontalScrollStateValue.value, scrollStateValue.value,
            max(0.0, base.w - resolvedTextViewport.w), max(0.0, base.h - resolvedTextViewport.h))
    }

    private func resolveTextViewport(ctx: UiContext): Rect {
        let base = textViewport(frame)
        let docLines = lines()
        let inset = scrollBarContentInset(scrollPolicy.bar, 8.0, contentInset: scrollPolicy.contentInset)
        var result = base
        var vertical = false
        var horizontal = false
        for (_ in 0..3) {
            resolvedWrap = wrapLayout(ctx, result.w)
            match (resolvedWrap) {
                case Some(layout) =>
                    resolvedContentHeight = Float32(layout.lines.size) * activeTypography.rowHeight
                    resolvedContentWidth = result.w
                case None =>
                    resolvedContentHeight = textContentHeight(docLines, typography: activeTypography)
                    resolvedContentWidth = contentWidth(ctx, docLines, viewportWidth: result.w)
            }
            vertical = vertical || resolvedContentHeight > result.h
            horizontal = horizontal || resolvedContentWidth > result.w
            let right: Float32 = if (vertical && showsVerticalScrollBar) {inset} else {0.0}
            let bottom: Float32 = if (horizontal && showsHorizontalScrollBar) {inset} else {0.0}
            let next = Rect(base.x, base.y, max(0.0, base.w - right), max(0.0, base.h - bottom))
            if (next.w == result.w && next.h == result.h) { break }
            result = next
        }
        verticalBarAdmitted = vertical && showsVerticalScrollBar && !scrollPolicy.bar.hidden()
        horizontalBarAdmitted = horizontal && showsHorizontalScrollBar && !scrollPolicy.bar.hidden()
        result
    }

    private func verticalBarFrame(): Rect {
        let corner: Float32 = if (horizontalBarAdmitted) {scrollPolicy.bar.width + 2.0 * scrollPolicy.bar.margin} else {0.0}
        Rect(frame.x, frame.y, frame.w, max(0.0, frame.h - corner))
    }

    private func horizontalBarFrame(): Rect {
        let corner: Float32 = if (verticalBarAdmitted) {scrollPolicy.bar.width + 2.0 * scrollPolicy.bar.margin} else {0.0}
        Rect(frame.x, frame.y, max(0.0, frame.w - corner), frame.h)
    }

    private func display(): TextAreaDisplayProjection {
        displayCache.resolve(text.value, text.revision, compositionStateValue.value)
    }

    // Cached display revision includes transient preedit without changing document revision.
    private func lines(): Array<String> {
        let projection = display()
        lineCache.lines(projection.text, displayCache.revision)
    }

    private func wrapLayout(ctx: UiContext, width: Float32): ?TextAreaWrapLayout {
        match (wrapModeValue) {
            case TextAreaWrapMode.NoWrap => None
            case TextAreaWrapMode.SoftWrap => Some(resolveWrapLayout(ctx, width))
        }
    }

    // Soft-wrap rows are immutable for one display revision, width and typography; the bounded
    // cache serves layout, draw, caret reveal, hit-testing and the public visual-row queries.
    private func resolveWrapLayout(ctx: UiContext, width: Float32): TextAreaWrapLayout {
        let projection = display()
        wrapCache.resolve(ctx, projection.text, width, displayCache.revision, activeTypography)
    }

    /** Internal diagnostic: how many times this editor built soft-wrap rows (cache misses). */
    internal func wrapBuildCount(): Int64 { wrapCache.buildCount() }

    /** Internal diagnostic: resets the soft-wrap build counter for a measured frame window. */
    internal func resetWrapBuildCount(): Unit { wrapCache.resetBuildCount() }

    private func visualRowCount(ctx: UiContext, width: Float32, docLines: Array<String>): Int64 {
        match (wrapLayout(ctx, width)) {
            case Some(layout) => layout.lines.size
            case None => docLines.size
        }
    }

    private func contentWidth(ctx: UiContext, docLines: Array<String>, viewportWidth!: Float32 = 0.0): Float32 {
        if (let Some(_) <- wrapLayout(ctx, viewportWidth)) { return viewportWidth }
        if (let Some(native) <- nativeDocument(ctx)) { return native.width(ctx) }
        lineCache.maxLineWidth(ctx, docLines, displayCache.revision, activeTypography)
    }

    private func nativeDocument(ctx: UiContext): ?TextAreaNativeDocument {
        if (!ctx.renderer.platformTextLayoutEnabled() || (activeTypography.style.ttfFlags() & 0x0E) != 0) { return None }
        match (wrapModeValue) {
            case TextAreaWrapMode.SoftWrap => return None
            case TextAreaWrapMode.NoWrap => ()
        }
        let projection = display()
        let revision = match (decorationSource) { case Some(value) => value.revision case None => UInt64(0) }
        let snapshot: ?TextAreaDecorationSnapshot = match (decorationSource) {
            case Some(value) => Some(value.get())
            case None => None
        }
        Some(nativeCache.resolve(projection.text, displayCache.revision, revision, ctx.theme.text, snapshot, { =>
            decorationCache.visibleRuns(text.value, text.revision, decorationSource, 0,
                lineCache.lines(projection.text, displayCache.revision).size,
                display: Some(projection), displayRevision: displayCache.revision)
        }, boundaryCache, typography: activeTypography))
    }

    private func nativeLayoutIdentity(ctx: UiContext): String {
        "${nativeCache.revision}|" + activeTypography.key(ctx)
    }

    public func draw(ctx: UiContext): Unit {
        refreshTypography(ctx)
        if (isEditable && ctx.hasFocus(id)) {
            ctx.requestTextInput()
            claimEditingBackSlot(ctx)
        }
        let edit = editState()
        edit.normalizeCursor()
        reconcileComposition(ctx)
        let docLines = lines()
        resolvedTextViewport = resolveTextViewport(ctx)
        let viewport = resolvedTextViewport
        let visual = resolvedWrap
        let visualRows = match (visual) {
            case Some(layout) => layout.lines.size
            case None => docLines.size
        }
        let contentW = resolvedContentWidth
        // Clamp writes only on change: draw runs every frame, and the offset may be an
        // externally owned state whose observers should not fire for no-op writes.
        let clampedScroll = clampScrollOffset(scrollStateValue.value, Float32(visualRows) * activeTypography.rowHeight,
            viewport.h)
        if (clampedScroll != scrollStateValue.value) {
            scrollStateValue.value = clampedScroll
            cancelScrollMotion(scrollMotion, scrollStateValue)
        }
        let clampedHorizontalScroll = clampScrollOffset(horizontalScrollStateValue.value, contentW, viewport.w)
        if (clampedHorizontalScroll != horizontalScrollStateValue.value) {
            horizontalScrollStateValue.value = clampedHorizontalScroll
            cancelScrollMotion(horizontalScrollMotion, horizontalScrollStateValue)
        }
        // A resized viewport can hide an unchanged caret. Track dimensions, not
        // origin or scroll offsets, so moving the editor or ordinary wheel frames
        // cannot pull a deliberately scrolled viewport back to the caret.
        if (ctx.hasFocus(id) && (cursorStateValue.value != lastObservedCursor.value ||
            displayCache.revision != lastObservedDisplay.value ||
            nativeLayoutIdentity(ctx) != lastObservedNativeLayout.value ||
            viewport.w != lastObservedViewport.value.w || viewport.h != lastObservedViewport.value.h)) {
            revealCaret(ctx, contentW, viewport)
        }
        let projection = display()
        var geometry: ?SemanticTextGeometry = None
        if (!projection.active) {
            if (let Some(native) <- nativeDocument(ctx)) {
                geometry = native.semanticGeometry(ctx, viewport, scrollStateValue.value, horizontalScrollStateValue.value)
            }
        }
        recordControlSemantics(ctx, frame, "TextArea", ControlSemantics(
            "textarea", label: semanticLabel, value: text.value,
            action: if (isEditable) { "TextArea.edit()" } else { "" },
            shortcut: if (isEditable) { "TextInput" } else { "" }, actionOwner: id,
            readOnly: Some(!isEditable), focused: Some(ctx.hasFocus(id)), editable: Some(isEditable),
            selectionStart: Some(edit.selectionStart()), selectionEnd: Some(edit.selectionEnd()),
            selectionFocus: Some(edit.cursor.value), textGeometry: geometry, typedActions: [SemanticActionKind.Focus]
        ))
        let content = TextAreaContent(projection.text, projection.cursor(cursorStateValue.value), scrollStateValue.value,
            horizontalScroll: horizontalScrollStateValue.value)
        let firstLine = Int64(max(0.0, content.scroll) / activeTypography.rowHeight)
        let lastLine = firstLine + Int64(viewport.h / activeTypography.rowHeight) + 2
        let decorationRuns = if (let Some(_) <- visual) {
            // SoftWrap scroll is measured in visual rows, while decorationCache
            // indexes logical lines; use the complete logical window here so a
            // decoration remains visible after a wrapped-row scroll.
            decorationCache.visibleRuns(text.value, text.revision, decorationSource,
                0, docLines.size, display: Some(projection), displayRevision: displayCache.revision)
        } else {
            decorationCache.visibleRuns(text.value, text.revision, decorationSource,
                firstLine, lastLine, display: Some(projection), displayRevision: displayCache.revision)
        }
        drawTextAreaBox(ctx, frame, id, content, docLines,
            if (projection.active) { projection.selectionStart } else { edit.selectionStart() },
            if (projection.active) { projection.selectionEnd } else { edit.selectionEnd() },
            ctx.hasFocus(id), showsVerticalScrollBar, showsHorizontalScrollBar, scrollBar,
            hScrollBar, chromeMode, wrapModeValue, decorationRuns,
            projection, contentW, nativeDocument(ctx), boundaryCache, isEditable, visual, viewport,
            verticalBarFrame(), horizontalBarFrame(), typography: activeTypography)
        recordLayoutMetrics()
    }

    public func handle(ctx: UiContext, event: UiEvent): Bool {
        refreshTypography(ctx)
        reconcileComposition(ctx)
        claimHoverIfInside(ctx, event, frame, id, CursorShape.Text)
        let edit = editState()
        match (event) {
            case UiEvent.MouseDown(MouseButton.Left, x, y) =>
                let docLines = lines()
                let viewport = resolvedTextViewport
                if (showsVerticalScrollBar && scrollBar.press(ctx, verticalBarFrame(), scrollStateValue,
                    Float32(visualRowCount(ctx, viewport.w, docLines)) * activeTypography.rowHeight,
                    viewport.h, x, y)) {
                    cancelScrollMotion(scrollMotion, scrollStateValue)
                    return true
                }
                if (showsHorizontalScrollBar && hScrollBar.press(ctx, horizontalBarFrame(), horizontalScrollStateValue,
                    contentWidth(ctx, docLines, viewportWidth: viewport.w), viewport.w, x, y)) {
                    cancelScrollMotion(horizontalScrollMotion, horizontalScrollStateValue)
                    return true
                }
                return pressAt(ctx, edit, x, y)
            case UiEvent.MouseMove(x, y) =>
                if (showsVerticalScrollBar && scrollBar.drag(ctx, verticalBarFrame(), scrollStateValue,
                    Float32(visualRowCount(ctx, resolvedTextViewport.w, lines())) * activeTypography.rowHeight,
                    resolvedTextViewport.h, y)) {
                    cancelScrollMotion(scrollMotion, scrollStateValue)
                    return true
                }
                if (showsHorizontalScrollBar && hScrollBar.drag(ctx, horizontalBarFrame(), horizontalScrollStateValue,
                    contentWidth(ctx, lines(), viewportWidth: resolvedTextViewport.w), resolvedTextViewport.w, x)) {
                    cancelScrollMotion(horizontalScrollMotion, horizontalScrollStateValue)
                    return true
                }
                if (ctx.isDragging(id) && ctx.leftMouseDown) {
                    edit.extendTo(pointOffset(ctx, x, y))
                    return true
                }
            case UiEvent.MouseWheel(wheelX, wheelY, pointerX, pointerY) =>
                // Content that fits leaves the wheel to an enclosing scroller (no dead zone).
                let docLines = lines()
                let viewport = resolvedTextViewport
                let contentW = contentWidth(ctx, docLines, viewportWidth: viewport.w)
                if (frame.contains(pointerX, pointerY) && wheelX != 0.0 &&
                    maxScrollOffset(contentW, viewport.w) > 0.0) {
                    applyWheelScroll(ctx, horizontalScrollMotion, horizontalScrollStateValue, -wheelX,
                        contentW, viewport.w, scrollPolicy)
                    return true
                }
                if (frame.contains(pointerX, pointerY) && ctx.keyModifiers().shift && wheelY != 0.0 &&
                    maxScrollOffset(contentW, viewport.w) > 0.0) {
                    applyWheelScroll(ctx, horizontalScrollMotion, horizontalScrollStateValue, wheelY,
                        contentW, viewport.w, scrollPolicy)
                    return true
                }
                let contentH = Float32(visualRowCount(ctx, viewport.w, docLines)) * activeTypography.rowHeight
                if (frame.contains(pointerX, pointerY) && maxScrollOffset(contentH, viewport.h) > 0.0) {
                    applyWheelScroll(ctx, scrollMotion, scrollStateValue, wheelY, contentH, viewport.h, scrollPolicy)
                    return true
                }
            case UiEvent.TextComposition(value) => return handleComposition(ctx, edit, value)
            case UiEvent.TextInput(value) => return commitComposition(ctx, edit, value)
            case UiEvent.WindowFocusChanged(false) => clearComposition()
            case UiEvent.KeyDown(Key.Escape, _) =>
                if (ctx.hasFocus(id) && compositionStateValue.value.active) {
                    clearComposition(); ctx.requestFrame(); return true
                }
            case UiEvent.KeyDown(Key.Enter, _) =>
                if (!ctx.hasFocus(id) || !isEditable) { return false }
                // Candidate confirmation belongs to the IME; only its commit writes text.
                if (compositionStateValue.value.active) { return true }
                return recordedEdit(ctx, {=> edit.insert("\n")})
            case UiEvent.KeyDown(Key.Backspace, _) => return recordedEdit(ctx, {=> edit.backspace()})
            case UiEvent.KeyDown(Key.Delete, _) => return recordedEdit(ctx, {=> edit.deleteForward()})
            case UiEvent.KeyDown(Key.Left, _) => return navigate(ctx,
                {=> moveAxis(ctx, edit, true, false, false)}, {=> moveAxis(ctx, edit, true, false, true)})
            case UiEvent.KeyDown(Key.Right, _) => return navigate(ctx,
                {=> moveAxis(ctx, edit, true, true, false)}, {=> moveAxis(ctx, edit, true, true, true)})
            case UiEvent.KeyDown(Key.Up, _) => return navigate(ctx,
                {=> moveAxis(ctx, edit, false, false, false)}, {=> moveAxis(ctx, edit, false, false, true)})
            case UiEvent.KeyDown(Key.Down, _) => return navigate(ctx,
                {=> moveAxis(ctx, edit, false, true, false)}, {=> moveAxis(ctx, edit, false, true, true)})
            case UiEvent.KeyDown(Key.Home, _) =>
                if (ctx.keyModifiers().ctrl) {
                    return navigate(ctx, {=> edit.moveToStart()}, {=> edit.extendToStart()})
                }
                return navigate(ctx, {=> edit.moveToLineStart()}, {=> edit.extendToLineStart()})
            case UiEvent.KeyDown(Key.End, _) =>
                if (ctx.keyModifiers().ctrl) {
                    return navigate(ctx, {=> edit.moveToEnd()}, {=> edit.extendToEnd()})
                }
                return navigate(ctx, {=> edit.moveToLineEnd()}, {=> edit.extendToLineEnd()})
            case UiEvent.KeyDown(Key.Letter(code), _) => return shortcut(ctx, edit, code)
            case UiEvent.Frame(_) =>
                // One-time initial focus, applied after the frame's pointer
                // events so a stray startup click cannot cancel it; mirrors TextField.
                if (autofocusRequested && !autofocusDone.value) {
                    ctx.focus(id, viaKeyboard: true)
                    autofocusDone.value = true
                }
            case _ => ()
        }
        false
    }

    public func isFlexible(): Bool {
        true
    }

    public func focusableId(): ?String {
        Some(id)
    }

    private func editState(): TextEditState {
        TextEditState(text, cursorStateValue, anchorStateValue, boundaryCache)
    }

    // Runs a mutating action while focused and editable, recording it for undo. The
    // before/after text comparison means a no-op edit adds no undo step.
    private func recordedEdit(ctx: UiContext, action: () -> Unit): Bool {
        if (!ctx.hasFocus(id) || !isEditable) {
            return false
        }
        let before = snapshot()
        action()
        if (text.value != before.text) {
            history.commit(before, ctx.frame.elapsedMs)
        }
        clearComposition()
        revealCaret(ctx)
        true
    }

    private func handleComposition(ctx: UiContext, edit: TextEditState, event: TextCompositionEvent): Bool {
        if (!ctx.hasFocus(id) || !isEditable) {
            return false
        }
        let replacementUnset = event.replacementStartByte == -1 && event.replacementEndByte == -1
        if (!replacementUnset &&
            !validCompositionReplacement(event.replacementStartByte, event.replacementEndByte)) {
            return false
        }
        match (event.phase) {
            case TextCompositionPhase.Cancel =>
                clearComposition()
                return true
            case TextCompositionPhase.Commit => return commitComposition(ctx, edit, event.text, isolated: true)
            case TextCompositionPhase.Begin => publishComposition(edit, event, true)
            case TextCompositionPhase.Update => publishComposition(edit, event, false)
        }
        ctx.requestFrame()
        true
    }

    private func publishComposition(
        edit: TextEditState,
        event: TextCompositionEvent,
        captureCurrentRange: Bool
    ): Unit {
        compositionStateValue.value = updatedTextComposition(text.value, text.revision,
            compositionStateValue.value, edit, event, captureCurrentRange)
    }

    private func commitComposition(ctx: UiContext, edit: TextEditState, value: String,
        isolated!: Bool = false): Bool {
        if (!ctx.hasFocus(id) || !isEditable) {
            return false
        }
        let composition = compositionStateValue.value
        let separateGroup = isolated || composition.active
        if (composition.active && composition.documentRevision == text.revision &&
            validCompositionReplacement(composition.replacementStartByte, composition.replacementEndByte)) {
            cursorStateValue.value = composition.replacementEndByte
            anchorStateValue.value = composition.replacementStartByte
        }
        // Match TextField: isolate composition while retaining ordinary typing coalescing.
        if (separateGroup) { history.breakGroup() }
        let handled = recordedEdit(ctx, {=> edit.insert(value)})
        if (separateGroup) { history.breakGroup() }
        handled
    }

    private func validCompositionReplacement(start: Int64, end: Int64): Bool {
        validTextCompositionRange(text.value, start, end)
    }

    private func clearComposition(): Unit {
        let previous = compositionStateValue.value
        if (previous.active || !previous.preedit.isEmpty()) {
            compositionStateValue.value = TextCompositionSnapshot(generation: previous.generation + UInt64(1))
        }
    }

    /*
     * Back belongs to the focused editor before it belongs to a page, so a Back that arrives
     * while a preedit is open cancels the composition instead of popping the screen out from
     * under text the user is still writing. The claim is re-declared every frame; dropping it
     * (focus moved, area became read-only, area stopped drawing) hands Back back to the page by
     * ordinary priority order.
     */
    private func claimEditingBackSlot(ctx: UiContext): Unit {
        ctx.claimEditingBack(id,
            hasActiveComposition: {=> compositionStateValue.value.active},
            cancel: {=> cancelCompositionForBack()})
    }

    // Composition-only cancel: the document, the caret, the selection, the scroll offset and the
    // undo history all stay untouched, which is exactly what an IME cancel does.
    private func cancelCompositionForBack(): Unit {
        clearComposition()
    }

    private func reconcileComposition(ctx: UiContext): Unit {
        if (!ctx.hasFocus(id) || !isEditable || compositionStateValue.value.documentRevision != text.revision) {
            clearComposition()
        }
    }

    private func snapshot(): TextSnapshot {
        TextSnapshot(text.value, cursorStateValue.value, anchorStateValue.value)
    }

    private func applySnapshot(state: TextSnapshot): Unit {
        clearComposition()
        text.value = state.text
        cursorStateValue.value = state.cursor
        anchorStateValue.value = state.anchor
        revealCaretLine() // draw performs the metric-aware horizontal reveal after undo/redo
    }

    /*
     * Vertical caret follow: keeps the caret's line inside the viewport after keyboard
     * edits and navigation, scrolling the minimal distance (top-align when above, bottom-
     * align when below). Pointer paths need no follow — the pointer is already in view.
     */
    private func revealCaretLine(): Unit {
        let viewportH = resolvedTextViewport.h
        if (viewportH <= 0.0) {
            return
        }
        let projection = display()
        let position = projection.cursor(cursorStateValue.value)
        let rowTop = Float32(textCursorLineIndex(projection.text, position)) * activeTypography.rowHeight
        var scroll = scrollStateValue.value
        if (rowTop < scroll) {
            scroll = rowTop
        } else if (rowTop + activeTypography.rowHeight > scroll + viewportH) {
            scroll = rowTop + activeTypography.rowHeight - viewportH
        }
        let clamped = clampScrollOffset(scroll, textContentHeight(lines(), typography: activeTypography), viewportH)
        if (clamped != scrollStateValue.value) {
            scrollStateValue.value = clamped
        }
        cancelScrollMotion(scrollMotion, scrollStateValue)
    }

    private func revealCaret(ctx: UiContext): Unit {
        let docLines = lines()
        let viewport = resolvedTextViewport
        revealCaret(ctx, contentWidth(ctx, docLines, viewportWidth: viewport.w), viewport)
    }

    private func revealCaret(ctx: UiContext, contentW: Float32, viewport: Rect): Unit {
        if (viewport.w <= 0.0 || viewport.h <= 0.0) {
            return
        }
        let projection = display()
        if (let Some(layout) <- wrapLayout(ctx, viewport.w)) {
            let rowTop = Float32(layout.rowForOffset(projection.cursor(cursorStateValue.value))) * activeTypography.rowHeight
            var vertical = scrollStateValue.value
            if (rowTop < vertical) {
                vertical = rowTop
            } else if (rowTop + activeTypography.rowHeight > vertical + viewport.h) {
                vertical = rowTop + activeTypography.rowHeight - viewport.h
            }
            let clampedVertical = clampScrollOffset(vertical, Float32(layout.lines.size) * activeTypography.rowHeight, viewport.h)
            if (clampedVertical != scrollStateValue.value) { scrollStateValue.value = clampedVertical }
            cancelScrollMotion(scrollMotion, scrollStateValue)
        } else {
            revealCaretLine()
        }
        let position = projection.cursor(cursorStateValue.value)
        let lineStart = lineStartBeforeOrAt(projection.text, position)
        let caretX = match (wrapLayout(ctx, viewport.w)) {
            case Some(layout) => layout.caretX(ctx, layout.rowForOffset(position), position)
            case None => match (nativeDocument(ctx)) {
            case Some(native) => native.caret(ctx, position, boundaryCache)
            case None => ctx.renderer.textWidth(projection.text[lineStart..position], pointSize: activeTypography.pointSize, style: activeTypography.style, font: activeTypography.font)
            }
        }
        var offset = horizontalScrollStateValue.value
        if (caretX < offset) {
            offset = caretX
        } else if (caretX + TEXT_AREA_CARET_RESERVE > offset + viewport.w) {
            offset = caretX + TEXT_AREA_CARET_RESERVE - viewport.w
        }
        let clamped = clampScrollOffset(offset, contentW, viewport.w)
        if (clamped != horizontalScrollStateValue.value) {
            horizontalScrollStateValue.value = clamped
        }
        cancelScrollMotion(horizontalScrollMotion, horizontalScrollStateValue)
        lastObservedCursor.value = cursorStateValue.value
        lastObservedDisplay.value = displayCache.revision
        lastObservedViewport.value = Size(viewport.w, viewport.h)
        lastObservedNativeLayout.value = nativeLayoutIdentity(ctx)
    }

    private func pointOffset(ctx: UiContext, x: Float32, y: Float32): Int64 {
        let projection = display()
        let viewport = resolvedTextViewport
        if (let Some(layout) <- wrapLayout(ctx, viewport.w)) {
            let row = Int64(max(0.0, y - viewport.y + scrollStateValue.value) / activeTypography.rowHeight)
            return projection.documentOffset(layout.hit(ctx, row,
                x - viewport.x))
        }
        if (let Some(native) <- nativeDocument(ctx)) {
            let row = Int64(max(0.0, y - viewport.y + scrollStateValue.value) / activeTypography.rowHeight)
            return projection.documentOffset(native.hit(ctx, row,
                x - viewport.x + horizontalScrollStateValue.value, boundaryCache))
        }
        let offset = textAreaCursorForPoint(ctx, frame, TextAreaContent(projection.text,
            projection.cursor(cursorStateValue.value), scrollStateValue.value,
            horizontalScroll: horizontalScrollStateValue.value), Point(x, y), typography: activeTypography)
        projection.documentOffset(offset)
    }

    private func pressAt(ctx: UiContext, edit: TextEditState, x: Float32, y: Float32): Bool {
        if (frame.contains(x, y)) {
            let offset = pointOffset(ctx, x, y)
            clearComposition()
            ctx.focus(id)
            if (ctx.clickCount == 2) {
                edit.selectWordAt(offset)
            } else if (ctx.clickCount >= 3) {
                edit.selectLineAt(offset)
            } else {
                edit.moveTo(offset)
                ctx.beginDrag(id) // a press-drag extends the selection (see MouseMove)
            }
            history.breakGroup() // edits before and after a caret jump undo separately
            return true
        }
        false
    }

    private func moveAxis(ctx: UiContext, edit: TextEditState, horizontal: Bool, forward: Bool, grow: Bool): Unit {
        var softWrap = false
        match (wrapModeValue) {
            case TextAreaWrapMode.SoftWrap => softWrap = true
            case TextAreaWrapMode.NoWrap => ()
        }
        if (!horizontal && softWrap) {
            let viewport = resolvedTextViewport
            if (let Some(layout) <- wrapLayout(ctx, viewport.w)) {
                let current = layout.rowForOffset(cursorStateValue.value)
                let next = current + if (forward) { 1 } else { -1 }
                if (next >= 0 && next < layout.lines.size) {
                    let x = layout.caretX(ctx, current, cursorStateValue.value)
                    let target = layout.hit(ctx, next, x)
                    if (grow) { edit.extendTo(target) } else { edit.moveTo(target) }
                }
                return
            }
        }
        if (let Some(native) <- nativeDocument(ctx)) {
            if (horizontal && !grow && edit.hasSelection()) {
                edit.moveTo(native.collapse(ctx, edit.selectionStart(), edit.selectionEnd(), forward, boundaryCache))
                return
            }
            let next = native.move(ctx, cursorStateValue.value, horizontal, forward, boundaryCache)
            if (grow) { edit.extendTo(next) } else { edit.moveTo(next) }
            return
        }
        if (horizontal) {
            if (forward) { if (grow) { edit.extendRight() } else { edit.moveRight() } }
            else { if (grow) { edit.extendLeft() } else { edit.moveLeft() } }
        } else {
            if (forward) { if (grow) { edit.extendLineDown() } else { edit.moveLineDown() } }
            else { if (grow) { edit.extendLineUp() } else { edit.moveLineUp() } }
        }
    }

    // Held Shift extends the selection; plain navigation collapses it. Navigation stays
    // available in read-only mode so text can be selected for copying.
    private func navigate(ctx: UiContext, moveCaret: () -> Unit, growSelection: () -> Unit): Bool {
        if (!ctx.hasFocus(id)) {
            return false
        }
        clearComposition()
        if (ctx.keyModifiers().shift) {
            growSelection()
        } else {
            moveCaret()
        }
        history.breakGroup() // edits before and after a caret jump undo separately
        revealCaret(ctx)
        true
    }

    private func shortcut(ctx: UiContext, edit: TextEditState, code: UInt8): Bool {
        if (!ctx.hasFocus(id) || !ctx.keyModifiers().command) {
            return false
        }
        if (code == AREA_LETTER_A) {
            edit.selectAll()
            return true
        } else if (code == AREA_LETTER_C) {
            let _ = copySelection(edit)
            return true
        } else if (code == AREA_LETTER_X) {
            if (isEditable) {
                return recordedEdit(ctx, {=> if (copySelection(edit)) {
                    let _ = edit.deleteSelection()
                }})
            }
            let _ = copySelection(edit) // read-only: cut degrades to copy
            return true
        } else if (code == AREA_LETTER_V) {
            if (isEditable) {
                return recordedEdit(ctx, {=> pasteClipboard(edit)})
            }
            return true
        } else if (code == AREA_LETTER_Z) {
            if (isEditable) {
                if (ctx.keyModifiers().shift) {
                    redo()
                } else {
                    undo()
                }
            }
            return true
        } else if (code == AREA_LETTER_Y) {
            if (isEditable) {
                redo()
            }
            return true
        }
        false
    }

    // Clipboard access can fail without a desktop session; treat it as best-effort.
    private func copySelection(edit: TextEditState): Bool {
        if (!edit.hasSelection()) {
            return false
        }
        try {
            Clipboard.setText(edit.selectedText())
            true
        } catch (_: Exception) {
            false
        }
    }

    private func pasteClipboard(edit: TextEditState): Unit {
        try {
            let clip = Clipboard.getText()
            if (clip.size > 0) {
                // Line breaks are kept (this is the multi-line control), but Windows CRLF is
                // normalised: a raw \r at each line end breaks End/Backspace and measurement.
                edit.insert(clip.replace("\r\n", "\n").replace("\r", "\n"))
            }
        } catch (_: Exception) {
            ()
        }
    }
}

private func drawTextAreaBox(
    ctx: UiContext,
    frame: Rect,
    id: String,
    content: TextAreaContent,
    lines: Array<String>,
    selStart: Int64,
    selEnd: Int64,
    focused: Bool,
    showVerticalScrollBar: Bool,
    showHorizontalScrollBar: Bool,
    verticalBar: ScrollBar,
    horizontalBar: HScrollBar,
    chrome: TextAreaChrome,
    wrapMode: TextAreaWrapMode,
    decorations: Array<TextAreaDecorationRun>,
    composition: TextAreaDisplayProjection,
    contentW: Float32,
    native: ?TextAreaNativeDocument,
    affinity: TextBoundaryCache,
    editable: Bool,
    wrapped: ?TextAreaWrapLayout,
    viewport: Rect,
    verticalFrame: Rect,
    horizontalFrame: Rect,
    typography!: TextAreaTypography = TextAreaTypography()
): Unit {
    match (chrome) {
        case TextAreaChrome.Field => drawTextBoxChrome(ctx, frame, id)
        case TextAreaChrome.None => ()
    }
    ctx.renderer.pushClip(viewport)
    try {
        if (let Some(layout) <- wrapped) {
            drawWrappedTextArea(ctx, viewport, content.text, layout, content.scroll, content.cursor,
                selStart, selEnd, decorations, composition, focused, editable)
        } else if (let Some(document) <- native) {
            document.draw(ctx, viewport, content, id, selStart, selEnd, composition, affinity,
                editable: editable)
        } else {
            drawTextAreaDecorationBackgrounds(ctx, viewport, content, decorations, typography: typography)
            if (focused) {
                drawTextAreaSelection(ctx, viewport, content, selStart, selEnd, typography: typography)
            }
            match (wrapMode) {
                case TextAreaWrapMode.NoWrap =>
                    if (decorations.isEmpty()) {
                        drawLines(ctx, viewport, lines, content.scroll, content.horizontalScroll, typography: typography)
                    } else {
                        drawDecoratedLines(ctx, viewport, content, decorations, typography: typography)
                    }
                case TextAreaWrapMode.SoftWrap => ()
            }
            drawTextAreaCursor(ctx, viewport, id, content, editable: editable, typography: typography)
            drawTextAreaComposition(ctx, viewport, id, content, composition, typography: typography)
        }
    } finally { ctx.renderer.popClip() }
    if (showVerticalScrollBar) {
        let contentHeight = match (wrapped) {
            case Some(layout) => Float32(layout.lines.size) * typography.rowHeight
            case None => textContentHeight(lines, typography: typography)
        }
        verticalBar.draw(ctx, verticalFrame, content.scroll, contentHeight, viewport.h)
    }
    if (showHorizontalScrollBar) {
        horizontalBar.draw(ctx, horizontalFrame, content.horizontalScroll, contentW, viewport.w)
    }
}

private func drawTextAreaComposition(
    ctx: UiContext,
    viewport: Rect,
    id: String,
    content: TextAreaContent,
    composition: TextAreaDisplayProjection,
    typography!: TextAreaTypography = TextAreaTypography()
): Unit {
    if (!ctx.hasFocus(id) || !composition.active) {
        return
    }
    let start = composition.preeditStart
    let line = textCursorLineIndex(content.text, start)
    let lineStart = lineStartBeforeOrAt(content.text, start)
    let x = viewport.x - content.horizontalScroll +
        ctx.renderer.textWidth(content.text[lineStart..start], pointSize: typography.pointSize,
            style: typography.style, font: typography.font)
    let y = viewport.y + Float32(line) * typography.rowHeight - content.scroll
    let width = ctx.renderer.textWidth(content.text[lineStart..composition.preeditEnd],
        pointSize: typography.pointSize,
            style: typography.style, font: typography.font) - ctx.renderer.textWidth(content.text[lineStart..start],
        pointSize: typography.pointSize, style: typography.style, font: typography.font)
    let lineHeight = min(ctx.renderer.textHeight(pointSize: typography.pointSize,
        style: typography.style, font: typography.font), typography.rowHeight)
    if (y + lineHeight < viewport.y || y > viewport.bottom() || x > viewport.right()) {
        return
    }
    // Text and caret were already painted from the complete transient display.
    // Only the composition underline remains; never overpaint a second text run.
    if (width > 0.0) {
        ctx.renderer.strokeLine(x, y + lineHeight - 1.0, x + width, y + lineHeight - 1.0,
            Pen(width: 1.0, color: ctx.theme.accent))
    }
    ctx.requestFrame()
}

private func drawTextAreaDecorationBackgrounds(
    ctx: UiContext,
    viewport: Rect,
    content: TextAreaContent,
    decorations: Array<TextAreaDecorationRun>,
    typography!: TextAreaTypography = TextAreaTypography()
): Unit {
    let lineHeight = min(ctx.renderer.textHeight(pointSize: typography.pointSize,
        style: typography.style, font: typography.font), typography.rowHeight)
    for (run in decorations) {
        match (run.style.background) {
            case Some(color) =>
                let x = textAreaDecorationX(ctx, viewport, content.text, run.lineStart, run.startByte,
                    content.horizontalScroll, typography: typography)
                let width = ctx.renderer.textWidth(content.text[run.startByte..run.endByte],
                    pointSize: typography.pointSize, style: typography.style, font: typography.font)
                let y = viewport.y + Float32(run.lineIndex) * typography.rowHeight - content.scroll
                if (width > 0.0) {
                    ctx.renderer.fill(Rect(x, y, width, lineHeight), color)
                }
            case None => ()
        }
    }
}

private func drawDecoratedLines(
    ctx: UiContext,
    viewport: Rect,
    content: TextAreaContent,
    decorations: Array<TextAreaDecorationRun>,
    typography!: TextAreaTypography = TextAreaTypography()
): Unit {
    var lineIndex = Int64(max(0.0, content.scroll) / typography.rowHeight)
    var lineStart = startOfTextLine(content.text, lineIndex)
    var y = viewport.y - (content.scroll - Float32(Int64(max(0.0, content.scroll) / typography.rowHeight)) * typography.rowHeight)
    var runIndex: Int64 = 0
    while (lineStart <= content.text.size && y < viewport.bottom()) {
        let lineEnd = lineEndAfterOrAt(content.text, lineStart)
        var cursor = lineStart
        while (runIndex < decorations.size && decorations[runIndex].lineIndex < lineIndex) {
            runIndex += 1
        }
        var currentRun = runIndex
        while (currentRun < decorations.size && decorations[currentRun].lineIndex == lineIndex) {
            let run = decorations[currentRun]
            if (cursor < run.startByte) {
                drawTextAreaSlice(ctx, viewport, content.text, lineStart, cursor, run.startByte, y,
                    ctx.theme.text, None, TextAreaUnderlineShape.Straight, content.horizontalScroll, typography: typography)
            }
            let foreground = match (run.style.foreground) {
                case Some(color) => color
                case None => ctx.theme.text
            }
            drawTextAreaSlice(ctx, viewport, content.text, lineStart, run.startByte, run.endByte, y,
                foreground, run.style.underline, run.style.underlineShape, content.horizontalScroll, typography: typography)
            cursor = run.endByte
            currentRun += 1
        }
        if (cursor < lineEnd || lineStart == lineEnd) {
            drawTextAreaSlice(ctx, viewport, content.text, lineStart, cursor, lineEnd, y,
                ctx.theme.text, None, TextAreaUnderlineShape.Straight, content.horizontalScroll, typography: typography)
        }
        runIndex = currentRun
        if (lineEnd >= content.text.size) {
            break
        }
        lineStart = nextTextBoundary(content.text, lineEnd)
        lineIndex += 1
        y += typography.rowHeight
    }
}

internal func drawTextAreaSlice(
    ctx: UiContext,
    viewport: Rect,
    text: String,
    lineStart: Int64,
    start: Int64,
    end: Int64,
    y: Float32,
    foreground: Color,
    underline: ?Color,
    underlineShape: TextAreaUnderlineShape,
    horizontalScroll: Float32,
    typography!: TextAreaTypography = TextAreaTypography()
): Unit {
    let value = text[start..end]
    let x = textAreaDecorationX(ctx, viewport, text, lineStart, start, horizontalScroll, typography: typography)
    ctx.renderer.text(value, x, y, foreground, pointSize: typography.pointSize,
        style: typography.style, font: typography.font)
    match (underline) {
        case Some(color) =>
            let width = ctx.renderer.textWidth(value, pointSize: typography.pointSize,
                style: typography.style, font: typography.font)
            if (width > 0.0) {
                let lineHeight = min(ctx.renderer.textHeight(pointSize: typography.pointSize,
                    style: typography.style, font: typography.font), typography.rowHeight)
                drawTextAreaUnderline(ctx, x, y + lineHeight - 1.0, width, color, underlineShape)
            }
        case None => ()
    }
}

internal func drawTextAreaUnderline(
    ctx: UiContext,
    x: Float32,
    baseline: Float32,
    width: Float32,
    color: Color,
    shape: TextAreaUnderlineShape
): Unit {
    let pen = Pen(width: 1.0, color: color)
    match (shape) {
        case TextAreaUnderlineShape.Straight =>
            ctx.renderer.strokeLine(x, baseline, x + width, baseline, pen)
        case TextAreaUnderlineShape.Wave =>
            // Keep Draw IR bounded for very long diagnostics while still spanning the exact run.
            let step = max(Float32(3.0), width / Float32(256.0))
            let amplitude = Float32(1.5)
            var currentX = x
            var currentY = baseline
            var rising = true
            var segments: Int64 = 0
            while (currentX < x + width && segments < Int64(256)) {
                let nextX = if (segments == Int64(255)) {
                    x + width
                } else {
                    min(x + width, currentX + step)
                }
                let nextY = if (rising) { baseline - amplitude } else { baseline + amplitude }
                ctx.renderer.strokeLine(currentX, currentY, nextX, nextY, pen)
                currentX = nextX
                currentY = nextY
                rising = !rising
                segments += 1
            }
    }
}

private func textAreaDecorationX(
    ctx: UiContext,
    viewport: Rect,
    text: String,
    lineStart: Int64,
    offset: Int64,
    horizontalScroll: Float32,
    typography!: TextAreaTypography = TextAreaTypography()
): Float32 {
    viewport.x - horizontalScroll +
        ctx.renderer.textWidth(text[lineStart..offset], pointSize: typography.pointSize,
            style: typography.style, font: typography.font)
}

internal func drawTextBoxChrome(ctx: UiContext, frame: Rect, id: String): Unit {
    drawSurface(ctx, frame, ctx.theme.fieldSurface(ctx.showFocusRing(id)))
}

private func drawLines(ctx: UiContext, rect: Rect, lines: Array<String>, scroll: Float32,
    horizontalScroll: Float32, typography!: TextAreaTypography = TextAreaTypography()): Unit {
    var i = Int64(max(0.0, scroll) / typography.rowHeight)
    var y = rect.y - (scroll - Float32(Int64(max(0.0, scroll) / typography.rowHeight)) * typography.rowHeight)
    while (i < lines.size && y < rect.bottom()) {
        ctx.renderer.text(lines[i], rect.x - horizontalScroll, y, ctx.theme.text, pointSize: typography.pointSize,
            style: typography.style, font: typography.font)
        y += typography.rowHeight
        i += 1
    }
}

private func textContentHeight(lines: Array<String>, typography!: TextAreaTypography = TextAreaTypography()): Float32 {
    Float32(lines.size) * typography.rowHeight
}

private func textViewport(frame: Rect): Rect {
    textInputViewport(frame)
}
