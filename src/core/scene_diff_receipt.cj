package chui.core

import std.collection.ArrayList

/**
 * Counters for the retained scene build transaction.
 *
 * `committed` builds became visible; `rolledBack` builds were cancelled before
 * they reached present (a throw, a retired frame or a minimized window), and
 * `rolledBackEntries` counts the retained states that were undone with them.
 */
public struct RetainedBuildReceipt {
    public let committed: Int64
    public let rolledBack: Int64
    public let rolledBackEntries: Int64
    public let pending: Bool

    public init(committed: Int64, rolledBack: Int64, rolledBackEntries: Int64, pending: Bool) {
        this.committed = committed
        this.rolledBack = rolledBack
        this.rolledBackEntries = rolledBackEntries
        this.pending = pending
    }

    public func toJson(): String {
        "{\"protocol\":\"canghui.scene-build-receipt.v0\",\"committed\":${committed}," +
            "\"rolledBack\":${rolledBack},\"rolledBackEntries\":${rolledBackEntries}," +
            "\"pending\":${pending}}"
    }
}

/**
 * Stable content hash of one semantic snapshot: identity, role, label, value,
 * placeholder, state flags, actions and order. Geometry is deliberately excluded
 * so a layout-only change does not look like a semantic change; geometry
 * comparison stays with `SemanticTreeDiff`.
 */
public func sceneContentHash(snapshot: SemanticTreeSnapshot): String {
    var hash: Int64 = 2166136261
    for (node in snapshot.nodes) {
        hash = sceneHashNode(hash, node)
    }
    sceneHex(hash)
}

private func sceneHashNode(seed: Int64, node: SemanticNode): Int64 {
    var hash = seed
    hash = sceneHashStep(hash, node.id)
    hash = sceneHashStep(hash, node.role)
    hash = sceneHashStep(hash, node.widgetType)
    hash = sceneHashStep(hash, node.label)
    hash = sceneHashStep(hash, node.value)
    hash = sceneHashStep(hash, node.placeholder)
    hash = sceneHashStep(hash, node.parentId)
    hash = sceneHashStep(hash, node.order.toString())
    hash = sceneHashStep(hash, if (node.enabled) { "1" } else { "0" })
    hash = sceneHashStep(hash, if (node.readOnly) { "1" } else { "0" })
    hash = sceneHashStep(hash, sceneOptionalFlag(node.selected))
    hash = sceneHashStep(hash, sceneOptionalFlag(node.expanded))
    hash = sceneHashStep(hash, sceneOptionalFlag(node.focused))
    hash = sceneHashStep(hash, sceneOptionalFlag(node.editable))
    for (action in node.actions) {
        hash = sceneHashStep(hash, semanticActionName(action))
    }
    hash
}

private func sceneOptionalFlag(value: ?Bool): String {
    match (value) {
        case Some(flag) => if (flag) { "1" } else { "0" }
        case None => "-"
    }
}

private func sceneHashStep(seed: Int64, text: String): Int64 {
    // 32-bit FNV-1a kept inside Int64: every product stays below 2^56, so the
    // checked-multiply runtime never sees an overflow.
    var hash = seed
    for (rune in text.toRuneArray()) {
        hash = hash ^ (Int64(UInt32(rune)) & 0xFF)
        hash = (hash * 16777619) & 0xFFFFFFFF
    }
    // Field separator keeps ("ab","c") distinct from ("a","bc").
    hash = hash ^ 0x1F
    (hash * 16777619) & 0xFFFFFFFF
}

private func sceneHex(value: Int64): String {
    let runes = "0123456789abcdef".toRuneArray()
    var out = ""
    var shift = 28
    while (shift >= 0) {
        let nibble = (value >> shift) & 0xF
        out += runes[nibble].toString()
        shift -= 4
    }
    out
}

/**
 * A diff plus the receipts needed to compare two runs: both content hashes, the
 * revision pair, the changed id sets and whether anything semantic moved.
 */
public struct SceneDiffReceipt {
    public let windowId: String
    public let fromRevision: UInt64
    public let toRevision: UInt64
    public let fromHash: String
    public let toHash: String
    public let added: Array<String>
    public let removed: Array<String>
    public let changed: Array<String>

    public init(before: SemanticTreeSnapshot, after: SemanticTreeSnapshot) {
        if (before.windowId != after.windowId) {
            throw IllegalArgumentException("scene diff requires the same window on both sides")
        }
        let added = ArrayList<String>()
        for (node in after.nodes) {
            if (before.node(node.id).isNone()) { added.add(node.id) }
        }
        let removed = ArrayList<String>()
        for (node in before.nodes) {
            if (after.node(node.id).isNone()) { removed.add(node.id) }
        }
        let changed = ArrayList<String>()
        for (node in after.nodes) {
            match (before.node(node.id)) {
                case Some(previous) =>
                    if (sceneHashNode(2166136261, previous) != sceneHashNode(2166136261, node)) {
                        changed.add(node.id)
                    }
                case None => ()
            }
        }
        this.windowId = after.windowId
        this.fromRevision = before.revision
        this.toRevision = after.revision
        this.fromHash = sceneContentHash(before)
        this.toHash = sceneContentHash(after)
        this.added = added.toArray()
        this.removed = removed.toArray()
        this.changed = changed.toArray()
    }

    public func unchanged(): Bool { fromHash == toHash }

    public func toJson(): String {
        "{\"protocol\":\"canghui.scene-diff-receipt.v0\",\"windowId\":\"" +
            sceneJsonEscape(windowId) + "\",\"fromRevision\":${fromRevision}," +
            "\"toRevision\":${toRevision},\"fromHash\":\"${fromHash}\"," +
            "\"toHash\":\"${toHash}\",\"unchanged\":${unchanged()}," +
            "\"added\":${sceneJsonIds(added)},\"removed\":${sceneJsonIds(removed)}," +
            "\"changed\":${sceneJsonIds(changed)}}"
    }
}

/** Computes the receipt for two snapshots of the same window. */
public func sceneDiffReceipt(before: SemanticTreeSnapshot, after: SemanticTreeSnapshot): SceneDiffReceipt {
    SceneDiffReceipt(before, after)
}

private func sceneJsonIds(ids: Array<String>): String {
    var out = "["
    for (i in 0..ids.size) {
        if (i > 0) { out += "," }
        out += "\"${sceneJsonEscape(ids[i])}\""
    }
    out + "]"
}

private func sceneJsonEscape(value: String): String {
    var out = ""
    for (rune in value.toRuneArray()) {
        let code = UInt32(rune)
        if (code == 34) {
            out += "\\\""
        } else if (code == 92) {
            out += "\\\\"
        } else if (code < 32) {
            out += " "
        } else {
            out += rune.toString()
        }
    }
    out
}
