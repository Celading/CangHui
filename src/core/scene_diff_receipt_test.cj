package chui.core

import sdl.Rect

private func receiptNode(id: String, label: String, order!: Int64 = 0): SemanticNode {
    SemanticNode(id, Rect(0.0, 0.0, 10.0, 10.0), "Button", "button", order: order, label: label)
}

private func receiptSnapshot(nodes: Array<SemanticNode>, revision!: UInt64 = 1): SemanticTreeSnapshot {
    SemanticTreeSnapshot("window-a", revision, nodes)
}

@Test
func sceneContentHashIgnoresGeometryButCatchesSemantics(): Unit {
    let first = receiptSnapshot([receiptNode("a", "Save")])
    let moved = receiptSnapshot([SemanticNode("a", Rect(50.0, 50.0, 10.0, 10.0), "Button", "button",
        label: "Save")])
    let relabelled = receiptSnapshot([receiptNode("a", "Cancel")])
    @Expect(sceneContentHash(first), sceneContentHash(moved))
    @Expect(sceneContentHash(first) != sceneContentHash(relabelled), true)
    @Expect(sceneContentHash(first).size, 8)
}

@Test
func sceneDiffReceiptReportsAddedRemovedAndChanged(): Unit {
    let before = receiptSnapshot([receiptNode("a", "Save"), receiptNode("b", "Open", order: 1)])
    let after = receiptSnapshot([receiptNode("a", "Save as"), receiptNode("c", "Close", order: 1)])
    let receipt = sceneDiffReceipt(before, after)
    @Expect(receipt.added.size, 1)
    @Expect(receipt.added[0], "c")
    @Expect(receipt.removed.size, 1)
    @Expect(receipt.removed[0], "b")
    @Expect(receipt.changed.size, 1)
    @Expect(receipt.changed[0], "a")
    @Expect(receipt.unchanged(), false)
    @Expect(receipt.fromRevision, 1)
    @Expect(receipt.toRevision, 1)
}

@Test
func sceneDiffReceiptIsStableAndEscapesJson(): Unit {
    let quoted = SemanticTreeSnapshot("w\"1", 1, [receiptNode("a", "Save")])
    let receipt = sceneDiffReceipt(quoted, quoted)
    @Expect(receipt.unchanged(), true)
    @Expect(receipt.toJson().startsWith("{\"protocol\":\"canghui.scene-diff-receipt.v0\""), true)
    @Expect(receipt.toJson().contains("w\\\"1"), true)
}

@Test
func sceneDiffReceiptRejectsMismatchedWindows(): Unit {
    let left = SemanticTreeSnapshot("window-a", 1, [receiptNode("a", "Save")])
    let right = SemanticTreeSnapshot("window-b", 1, [receiptNode("a", "Save")])
    var rejected = false
    try { let _ = sceneDiffReceipt(left, right) } catch (_: IllegalArgumentException) { rejected = true }
    @Expect(rejected, true)
}

@Test
func retainedBuildReceiptCountsCommitsAndRollbacks(): Unit {
    let store = StateStore()
    store.beginBuild()
    store.finishBuild()
    @Expect(store.retainedBuildReceipt().pending, false)
    store.beginBuild()
    store.cancelBuild()
    let receipt = store.retainedBuildReceipt()
    @Expect(receipt.rolledBack, 1)
    @Expect(receipt.toJson().startsWith("{\"protocol\":\"canghui.scene-build-receipt.v0\""), true)
}
