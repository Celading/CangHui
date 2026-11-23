package chui.core

import std.collection.{ArrayList, HashMap}

/*
 * The adapter side of accessibility: the contract a host implements, a pull channel for actions,
 * a stable tree digest, and a receipt that admits what it could not observe.
 *
 * What already exists and is NOT re-done here:
 *   - identity stability and stale-revision rejection: `SemanticNativeSession.publish`
 *   - push-based action ingress: `postAction` → `UiOwnerQueue`, drained by the owner
 *   - sensitive-text redaction: `SemanticRuntime` blanks a `password` value BEFORE it enters the
 *     tree (`semantic_runtime.cj:172`), so a digest over tree fields cannot contain one
 *
 * What is added:
 *   - the `NativeSemanticAdapter` contract, which the session file itself says it is not
 *   - `pollAction`, the pull half: a native screen reader asks "do you have an action for me",
 *     which is a different shape from the owner draining a queue of closures
 *   - a stable digest and a receipt
 *
 * The push and pull channels are not alternatives to each other. A host whose accessibility API is
 * callback-driven uses `postAction`; one whose API asks the app to hand it the next event uses
 * `pollAction`. Both end at the same `SemanticRuntime` authority.
 */

/** One action a host thread has taken and intends to execute. */
public struct PendingSemanticAction {
    public let nativeId: UInt64
    public let observedRevision: UInt64
    public let action: SemanticActionKind

    public init(nativeId: UInt64, observedRevision: UInt64, action: SemanticActionKind) {
        this.nativeId = nativeId
        this.observedRevision = observedRevision
        this.action = action
    }

    public func describe(): String {
        "native_id=${nativeId} revision=${observedRevision} action=${semanticActionName(action)}"
    }
}

/**
 * Pull-side action channel.
 *
 * `poll` removes the action it returns. Returning the same action twice would let a host execute
 * one user intent twice, and a double-fired accessibility activate is hard to notice in testing
 * because it usually looks like the UI simply responded.
 */
public class SemanticActionQueue {
    private let pending = ArrayList<PendingSemanticAction>()

    public init() {}

    public func post(action: PendingSemanticAction): Unit {
        pending.add(action)
    }

    /** Pops the oldest action, or `None` when there is nothing to hand out. */
    public func poll(): ?PendingSemanticAction {
        if (pending.isEmpty()) { return None }
        pending.remove(at: 0)
    }

    /** Reads without consuming, for diagnostics only. */
    public func peekCount(): Int64 { pending.size }

    public func clear(): Unit { pending.clear() }
}

/**
 * The contract a native host implements.
 *
 * Deliberately four methods: publish a snapshot, update geometry alone, hand out the next action,
 * and close. Anything more would be a platform-specific surface, and the point of this interface is
 * that VoiceOver, TalkBack and HarmonyOS accessibility can sit behind the same shape.
 */
public interface NativeSemanticAdapter {
    /** Publishes one committed semantic frame. Must reject a stale revision. */
    func publish(snapshot: SemanticNativeSnapshot): Unit
    /** Updates geometry without re-publishing content, for animation and rotation. */
    func updateGeometry(geometry: Array<SemanticNodeGeometry>): Unit
    /** Hands the host the next action to execute, or `None`. */
    func pollAction(): ?PendingSemanticAction
    /** Releases native resources. */
    func close(): Unit
}

/** Geometry for one node, separated from content so animation need not republish the tree. */
public struct SemanticNodeGeometry {
    public let id: String
    public let x: Float32
    public let y: Float32
    public let width: Float32
    public let height: Float32

    public init(id: String, x: Float32, y: Float32, width: Float32, height: Float32) {
        this.id = id
        this.x = x
        this.y = y
        this.width = width
        this.height = height
    }
}

/**
 * A digest over the semantic content that a native node's identity depends on.
 *
 * Sorted before folding: two publications of the same tree must produce the same digest, or a
 * receipt cannot be compared with an earlier one. Includes role, label, value, actions and
 * parentage — the things a screen reader actually reads — and excludes geometry, which changes
 * during animation without the content changing.
 *
 * Actions are folded as a **set**: the capabilities a node offers are what a screen reader can
 * invoke, and listing the same capabilities in a different order is the same accessibility state.
 * Actions were documented here from the start but were missing from the input, so changing one
 * node's actions left the digest unchanged and a receipt could not distinguish two different
 * states.
 *
 * This is a stable comparison digest, not a cryptographic hash: it answers "is this the same
 * accessibility state as before", not "could this be forged".
 *
 * Sensitive values are redacted upstream, before a node enters the tree, so nothing here has to
 * strip them — and nothing here may reintroduce them from another field.
 */
public func semanticTreeDigest(tree: SemanticTreeSnapshot): String {
    let lines = ArrayList<String>()
    for (node in tree.nodes) {
        lines.add(node.id + "|" + node.parentId + "|" + node.role + "|" + node.label + "|" +
            node.value + "|" + node.widgetType + "|actions=" + semanticActionSetKey(node.actions))
    }
    lines.sort()
    var seed = "window=" + tree.windowId + ";count=" + lines.size.toString() + ";"
    for (line in lines) {
        seed += line + ";"
    }
    return semanticStableDigest(seed)
}

/**
 * The stable key for one node's action set.
 *
 * Sorted and de-duplicated on purpose: the key must depend on which capabilities exist, not on the
 * order a widget declared them in and not on how many times one was listed. `activate,focus` and
 * `focus,activate` are one state, and a digest that said otherwise would report a content change
 * every time a builder reordered its declarations.
 */
func semanticActionSetKey(actions: Array<SemanticActionKind>): String {
    if (actions.isEmpty()) {
        return ""
    }
    let names = ArrayList<String>()
    for (action in actions) {
        let name = semanticActionName(action)
        var seen = false
        for (existing in names) {
            if (existing == name) {
                seen = true
                break
            }
        }
        if (!seen) {
            names.add(name)
        }
    }
    names.sort()
    var key = ""
    for (name in names) {
        if (key.size > 0) {
            key += ","
        }
        key += name
    }
    key
}

/** Every field a host must confirm before an accessibility claim can be called verified. */
public let ACCESSIBILITY_UNVERIFIED_FIELDS: Array<String> = [
    "screen_reader_spoken",
    "focus_traversal_observed",
    "action_delivered_to_native",
]

/**
 * What the framework can say about one published accessibility state.
 *
 * `unverifiedFields` is the important part. Whether VoiceOver actually spoke a label, or whether a
 * focus ring was drawn by the host, is not observable from inside this process, so those stay
 * listed rather than being assumed.
 */
public struct AccessibilityReceipt {
    public let treeDigest: String
    public let nodeCount: Int64
    public let platform: String
    public let osVersion: String
    public let artifactHash: String
    public let unverifiedFields: Array<String>

    public init(
        treeDigest: String,
        nodeCount: Int64,
        platform!: String = "",
        osVersion!: String = "",
        artifactHash!: String = "",
        unverifiedFields!: Array<String> = ACCESSIBILITY_UNVERIFIED_FIELDS
    ) {
        this.treeDigest = treeDigest
        this.nodeCount = nodeCount
        this.platform = platform
        this.osVersion = osVersion
        this.artifactHash = artifactHash
        this.unverifiedFields = unverifiedFields
    }

    /**
     * Stable machine-readable line.
     *
     * A missing platform or OS version is written `unverified`, not blank: an empty field reads as
     * "not applicable" and a receipt cannot then distinguish "not collected" from "not relevant".
     */
    public func describe(): String {
        var out = "protocol=canghui.accessibility.receipt.v1" +
            " digest=" + treeDigest +
            " nodes=" + nodeCount.toString() +
            " platform=" + (if (platform.isEmpty()) { "unverified" } else { platform }) +
            " os=" + (if (osVersion.isEmpty()) { "unverified" } else { osVersion }) +
            " artifact=" + (if (artifactHash.isEmpty()) { "unverified" } else { artifactHash })
        for (field in unverifiedFields) {
            out += " " + field + "=unverified"
        }
        out
    }
}

/** Builds a receipt from a tree. Platform facts stay unverified unless the caller supplies them. */
public func accessibilityReceipt(tree: SemanticTreeSnapshot): AccessibilityReceipt {
    AccessibilityReceipt(semanticTreeDigest(tree), Int64(tree.nodes.size))
}

/**
 * In-memory adapter.
 *
 * Exists so the contract can be exercised without a native host. A test that needed a real screen
 * reader to check "poll returns each action once" would never run in CI, and the exactly-once
 * property is the one most worth checking.
 */
public class RecordingSemanticAdapter <: NativeSemanticAdapter {
    private let queue = SemanticActionQueue()
    private var published: ?SemanticNativeSnapshot = None
    private var geometry: Array<SemanticNodeGeometry> = []
    private var closed = false
    private var publishCount: Int64 = 0

    public init() {}

    public func publish(snapshot: SemanticNativeSnapshot): Unit {
        if (closed) { throw IllegalStateException("semantic adapter is closed") }
        published = Some(snapshot)
        publishCount += 1
    }

    public func updateGeometry(value: Array<SemanticNodeGeometry>): Unit {
        if (closed) { throw IllegalStateException("semantic adapter is closed") }
        geometry = value
    }

    public func pollAction(): ?PendingSemanticAction {
        if (closed) { return None }
        queue.poll()
    }

    public func close(): Unit {
        closed = true
        queue.clear()
    }

    /** Test and diagnostic ingress; a real host posts from its own callback thread. */
    public func enqueueAction(action: PendingSemanticAction): Unit {
        if (closed) { return }
        queue.post(action)
    }

    public func isClosed(): Bool { closed }

    public func publishCountValue(): Int64 { publishCount }

    public func lastPublished(): ?SemanticNativeSnapshot { published }

    public func geometryCount(): Int64 { Int64(geometry.size) }

    public func pendingCount(): Int64 { queue.peekCount() }
}

/**
 * Stable digest, matching the shape the design-snapshot digests already use.
 *
 * Not a cryptographic hash and not claimed to be one: it exists so two publications of the same
 * tree compare equal and two different trees compare unequal. The length is folded in so a
 * truncated or extended payload cannot collide by coincidence.
 */
private func semanticStableDigest(value: String): String {
    var code: Int64 = 71
    for (byte in value.toArray()) { code = (code * 137 + Int64(byte)) % 2147483647 }
    "chui-hash-a11y:" + value.toArray().size.toString() + ":" + max(Int64(1), code).toString()
}
