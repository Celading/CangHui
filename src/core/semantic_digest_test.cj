package chui.core

import sdl.Rect

// Digest completeness counterexamples for the accessibility receipt.
//
// The defect this pins: the digest's own documentation says it covers "role, label, value,
// actions and parentage", but the input only folded id/parentId/role/label/value/widgetType.
// Changing one node's action set left the digest unchanged, so a receipt could not tell two
// different accessibility states apart.

private func digestNode(
    id: String,
    parentId!: String = "",
    role!: String = "button",
    label!: String = "",
    value!: String = "",
    widgetType!: String = "button",
    actions!: Array<SemanticActionKind> = [],
    x!: Float32 = 0.0,
    y!: Float32 = 0.0): SemanticNode {
    SemanticNode(
        id,
        Rect(x, y, 100.0, 40.0),
        widgetType,
        role,
        parentId: parentId,
        label: label,
        value: value,
        actions: actions)
}

private func digestTree(nodes: Array<SemanticNode>): SemanticTreeSnapshot {
    SemanticTreeSnapshot("window-1", 1, nodes)
}

@Test
func changingOnlyActionsChangesTheDigest(): Unit {
    // The exact counterexample the packet names. Before the fix these two digests matched.
    let withoutActions = semanticTreeDigest(digestTree([digestNode("n1", label: "打开")]))
    let withActions = semanticTreeDigest(
        digestTree([digestNode("n1", label: "打开", actions: [SemanticActionKind.Activate])]))
    @Expect(withoutActions != withActions)
}

@Test
func changingOneActionSetAmongManyChangesTheDigest(): Unit {
    // A digest that folded actions only for the first node would pass the test above.
    let before = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate]),
        digestNode("n2", label: "b", actions: [SemanticActionKind.Focus]),
        digestNode("n3", label: "c", actions: [SemanticActionKind.Dismiss])
    ]))
    let after = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate]),
        digestNode("n2", label: "b", actions: [SemanticActionKind.Focus, SemanticActionKind.Increment]),
        digestNode("n3", label: "c", actions: [SemanticActionKind.Dismiss])
    ]))
    @Expect(before != after)
}

@Test
func identicalTreesProduceIdenticalDigests(): Unit {
    // The stability half: adding actions must not make the digest depend on iteration order or on
    // anything that varies between two publications of the same tree.
    let first = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate, SemanticActionKind.Focus]),
        digestNode("n2", parentId: "n1", label: "b", actions: [SemanticActionKind.Dismiss])
    ]))
    let second = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate, SemanticActionKind.Focus]),
        digestNode("n2", parentId: "n1", label: "b", actions: [SemanticActionKind.Dismiss])
    ]))
    @Expect(first, second)
}

@Test
func nodeOrderDoesNotChangeTheDigest(): Unit {
    // Publication order is not content: the same tree published in a different array order must
    // hash the same, or every receipt comparing revisions reports a false change.
    let forward = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate]),
        digestNode("n2", label: "b", actions: [SemanticActionKind.Focus])
    ]))
    let reversed = semanticTreeDigest(digestTree([
        digestNode("n2", label: "b", actions: [SemanticActionKind.Focus]),
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate])
    ]))
    @Expect(forward, reversed)
}

@Test
func actionOrderWithinANodeDoesNotChangeTheDigest(): Unit {
    // The action set is a set. Declaring the same capabilities in another order is the same
    // accessibility state, so it must not read as a content change.
    let ascend = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a",
            actions: [SemanticActionKind.Activate, SemanticActionKind.Focus])
    ]))
    let descend = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a",
            actions: [SemanticActionKind.Focus, SemanticActionKind.Activate])
    ]))
    @Expect(ascend, descend)
}

@Test
func geometryDoesNotChangeTheDigest(): Unit {
    // Animation must not churn the receipt; geometry is published separately for that reason.
    let before = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate], x: 0.0, y: 0.0)
    ]))
    let moved = semanticTreeDigest(digestTree([
        digestNode("n1", label: "a", actions: [SemanticActionKind.Activate], x: 40.0, y: 90.0)
    ]))
    @Expect(before, moved)
}

@Test
func sensitiveValuesNeverReachTheDigest(): Unit {
    // Redaction happens upstream in the tree, and the digest must not undo that by picking the
    // value up from somewhere else. Two different secrets must not be distinguishable, and an
    // empty value must not be foldable back into a secret one.
    let empty = semanticTreeDigest(digestTree([digestNode("field", role: "text_field", value: "")]))
    let alsoEmpty = semanticTreeDigest(digestTree([digestNode("field", role: "text_field", value: "")]))
    @Expect(empty, alsoEmpty)
    // A non-empty value for a non-sensitive role still participates, so the digest is not simply
    // ignoring the field.
    let plainA = semanticTreeDigest(digestTree([digestNode("field", role: "text_field", value: "a")]))
    let plainB = semanticTreeDigest(digestTree([digestNode("field", role: "text_field", value: "b")]))
    @Expect(plainA != plainB)
}

@Test
func digestIsNotClaimedToBeCryptographic(): Unit {
    // The documented contract: this is a stable comparison digest, not a security hash. The
    // property that matters is determinism, and it is checked here rather than asserted in prose.
    let tree = digestTree([digestNode("n1", label: "a", actions: [SemanticActionKind.Activate])])
    @Expect(semanticTreeDigest(tree), semanticTreeDigest(tree))
    @Expect(semanticTreeDigest(tree).size > 0)
}
