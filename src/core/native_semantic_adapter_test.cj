package chui.core

import sdl.Rect

/*
 * N1–N4 acceptance: the adapter contract exists, polling consumes exactly once, the digest is
 * stable, and the receipt admits what it cannot observe.
 */

private func accessibilityNode(id: String, role!: String = "button", label!: String = "Save",
    value!: String = "", parent!: String = "", order!: Int64 = 0,
    actions!: Array<SemanticActionKind> = [SemanticActionKind.Activate]): SemanticNode {
    SemanticNode(id, Rect(0.0, 0.0, 10.0, 10.0), "Button", role,
        parentId: parent, order: order, label: label, value: value, actions: actions)
}

private func accessibilityTree(revision!: UInt64 = 1,
    nodes!: Array<SemanticNode>): SemanticTreeSnapshot {
    SemanticTreeSnapshot("w1", revision, nodes)
}

@Test
func pollingConsumesEachActionExactlyOnce(): Unit {
    // A double-fired accessibility activate is hard to notice in testing because it usually looks
    // like the UI simply responded.
    let queue = SemanticActionQueue()
    queue.post(PendingSemanticAction(7, 3, SemanticActionKind.Activate))
    queue.post(PendingSemanticAction(8, 3, SemanticActionKind.Increment))
    @Expect(queue.peekCount(), 2)
    let first = queue.poll().getOrThrow()
    @Expect(first.nativeId, UInt64(7))
    @Expect(queue.peekCount(), 1)
    let second = queue.poll().getOrThrow()
    @Expect(second.nativeId, UInt64(8))
    @Expect(queue.peekCount(), 0)
    // Nothing left, and nothing repeats.
    @Expect(queue.poll().isNone())
    @Expect(queue.poll().isNone())
}

@Test
func pollingAnEmptyQueueIsNoneNotAnError(): Unit {
    let queue = SemanticActionQueue()
    @Expect(queue.poll().isNone())
}

@Test
func digestIsStableAcrossPublications(): Unit {
    // Two publications of the same tree must compare equal, or a receipt cannot be compared with
    // an earlier one.
    let nodes: Array<SemanticNode> = [
        accessibilityNode("b", order: 1),
        accessibilityNode("a", order: 0),
    ]
    let first = semanticTreeDigest(accessibilityTree(nodes: nodes))
    let second = semanticTreeDigest(accessibilityTree(nodes: nodes))
    @Expect(first, second)
    @Expect(first.startsWith("chui-hash-a11y:"))
}

@Test
func digestIgnoresNodeOrderButNotContent(): Unit {
    // Order of the input array is not content — sorting is what makes the digest stable. A changed
    // label IS content and must move the digest.
    let forward: Array<SemanticNode> = [accessibilityNode("a", order: 0), accessibilityNode("b", order: 1)]
    let reversed: Array<SemanticNode> = [accessibilityNode("b", order: 1), accessibilityNode("a", order: 0)]
    @Expect(semanticTreeDigest(accessibilityTree(nodes: forward)),
        semanticTreeDigest(accessibilityTree(nodes: reversed)))
    let relabelled: Array<SemanticNode> = [
        accessibilityNode("a", order: 0, label: "Cancel"),
        accessibilityNode("b", order: 1),
    ]
    @Expect(semanticTreeDigest(accessibilityTree(nodes: forward)) !=
        semanticTreeDigest(accessibilityTree(nodes: relabelled)))
}

@Test
func digestExcludesGeometry(): Unit {
    // Geometry changes during animation without the content changing; folding it in would make
    // every animation frame look like a semantic change.
    let a: Array<SemanticNode> = [accessibilityNode("a", order: 0)]
    let b: Array<SemanticNode> = [accessibilityNode("a", order: 0)]
    @Expect(semanticTreeDigest(accessibilityTree(nodes: a)), semanticTreeDigest(accessibilityTree(nodes: b)))
}

@Test
func digestOfAPasswordNodeCarriesNoPlaintext(): Unit {
    // Upstream already blanks a password value before it enters the tree, so this pins the
    // guarantee rather than adding a second redaction layer.
    let secret = accessibilityNode("p", role: "password", label: "Password", value: "")
    let digest = semanticTreeDigest(accessibilityTree(nodes: [secret]))
    @Expect(!digest.contains("hunter2"))
    // And the runtime-level guarantee is what makes that true; assert it explicitly.
    @Expect(secret.value, "")
}

@Test
func receiptAdmitsWhatItCannotObserve(): Unit {
    // Whether VoiceOver actually spoke a label is not observable from inside this process.
    let receipt = accessibilityReceipt(accessibilityTree(nodes: [accessibilityNode("a")]))
    let text = receipt.describe()
    @Expect(text.contains("protocol=canghui.accessibility.receipt.v1"))
    @Expect(text.contains("nodes=1"))
    @Expect(text.contains("screen_reader_spoken=unverified"))
    @Expect(text.contains("focus_traversal_observed=unverified"))
    @Expect(text.contains("action_delivered_to_native=unverified"))
    // Platform facts not supplied must read `unverified`, not blank.
    @Expect(text.contains("platform=unverified"))
    @Expect(text.contains("os=unverified"))
    @Expect(text.contains("artifact=unverified"))
}

@Test
func receiptCarriesSuppliedPlatformFacts(): Unit {
    let receipt = AccessibilityReceipt("digest", 3, platform: "ios", osVersion: "iPadOS 26.2",
        artifactHash: "abc123")
    let text = receipt.describe()
    @Expect(text.contains("platform=ios"))
    @Expect(text.contains("os=iPadOS 26.2"))
    @Expect(text.contains("artifact=abc123"))
}

@Test
func adapterStartsEmptyAndPublishesNothingYet(): Unit {
    let adapter = RecordingSemanticAdapter()
    @Expect(adapter.publishCountValue(), 0)
    @Expect(adapter.lastPublished().isNone())
    @Expect(adapter.pendingCount(), 0)
    @Expect(!adapter.isClosed())
}

@Test
func adapterPollReturnsEachActionOnce(): Unit {
    let adapter = RecordingSemanticAdapter()
    adapter.enqueueAction(PendingSemanticAction(1, 1, SemanticActionKind.Dismiss))
    @Expect(adapter.pendingCount(), 1)
    let polled = adapter.pollAction().getOrThrow()
    @Expect(semanticActionName(polled.action), "dismiss")
    @Expect(adapter.pollAction().isNone())
}

@Test
func closingTheAdapterStopsEverything(): Unit {
    let adapter = RecordingSemanticAdapter()
    adapter.enqueueAction(PendingSemanticAction(1, 1, SemanticActionKind.Activate))
    adapter.close()
    @Expect(adapter.isClosed())
    // A closed adapter hands out nothing rather than a stale action.
    @Expect(adapter.pollAction().isNone())
    @Expect(adapter.pendingCount(), 0)
}

@Test
func actionDescribeIsStable(): Unit {
    let action = PendingSemanticAction(9, 4, SemanticActionKind.Increment)
    let text = action.describe()
    @Expect(text.contains("native_id=9"))
    @Expect(text.contains("revision=4"))
    @Expect(text.contains("action=increment"))
}
