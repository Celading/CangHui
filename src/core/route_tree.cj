package chui.core

import std.collection.ArrayList

/*
 * Route tree, route scopes and page lifecycle (S2).
 *
 * A route is data, not widget declaration order. Each node owns a `RouteScope` that
 * survives declarative rebuilds and is released only when the route is popped, reset or
 * dismissed. Stack pushes cover the page beneath; modals and sheets sit above a parent
 * that stays active; tabs keep one independent child stack each.
 *
 * Back resolution walks from the active leaf upward: a modal or sheet is dismissed first,
 * then the deepest stack pops, and only then does the parent navigator see the intent.
 */

public struct RouteParameter <: Equatable<RouteParameter> {
    public let name: String
    public let value: String

    public init(name: String, value: String) {
        this.name = name
        this.value = value
    }

    public operator func ==(other: RouteParameter): Bool {
        name == other.name && value == other.value
    }

    public operator func !=(other: RouteParameter): Bool { !(this == other) }
}

/**
 * Stable identity of a page. `restorationKey` is what the host persists; the default
 * falls back to `id` so a route is always restorable by its own name.
 */
public struct RouteLocation <: Equatable<RouteLocation> {
    public let id: String
    public let parameters: Array<RouteParameter>
    public let restorationKey: String

    public init(id: String, parameters!: Array<RouteParameter> = [],
        restorationKey!: String = "") {
        this.id = id
        this.parameters = parameters
        this.restorationKey = if (restorationKey.isEmpty()) { id } else { restorationKey }
    }

    public operator func ==(other: RouteLocation): Bool {
        if (id != other.id || restorationKey != other.restorationKey ||
            parameters.size != other.parameters.size) {
            return false
        }
        for (index in 0..parameters.size) {
            if (parameters[index] != other.parameters[index]) { return false }
        }
        true
    }

    public operator func !=(other: RouteLocation): Bool { !(this == other) }
}

/** How a node sits in the tree. */
public enum RoutePresentation <: Equatable<RoutePresentation> {
    | Root
    | Stack
    | Tab
    | Modal
    | Sheet
    | Split
    | Window

    public func code(): Int64 {
        match (this) {
            case Root => 0
            case Stack => 1
            case Tab => 2
            case Modal => 3
            case Sheet => 4
            case Split => 5
            case Window => 6
        }
    }

    public operator func ==(other: RoutePresentation): Bool { this.code() == other.code() }

    public operator func !=(other: RoutePresentation): Bool { !(this == other) }
}

/** Page lifecycle. Ordering is enforced by `RouteScope.enterPhase`. */
public enum RoutePhase <: Equatable<RoutePhase> {
    | Created
    | Entering
    | Active
    | Leaving
    | Covered
    | Retained
    | Suspended
    | Disposed

    public func code(): Int64 {
        match (this) {
            case Created => 0
            case Entering => 1
            case Active => 2
            case Leaving => 3
            case Covered => 4
            case Retained => 5
            case Suspended => 6
            case Disposed => 7
        }
    }

    public operator func ==(other: RoutePhase): Bool { this.code() == other.code() }

    public operator func !=(other: RoutePhase): Bool { !(this == other) }
}

private func routePhaseTransitionAllowed(from: RoutePhase, to: RoutePhase): Bool {
    match ((from, to)) {
        case (RoutePhase.Created, RoutePhase.Entering) => true
        case (RoutePhase.Entering, RoutePhase.Active) => true
        case (RoutePhase.Active, RoutePhase.Leaving) => true
        case (RoutePhase.Active, RoutePhase.Suspended) => true
        case (RoutePhase.Active, RoutePhase.Disposed) => true
        case (RoutePhase.Leaving, RoutePhase.Covered) => true
        case (RoutePhase.Leaving, RoutePhase.Disposed) => true
        case (RoutePhase.Covered, RoutePhase.Retained) => true
        case (RoutePhase.Covered, RoutePhase.Entering) => true
        case (RoutePhase.Covered, RoutePhase.Disposed) => true
        case (RoutePhase.Retained, RoutePhase.Entering) => true
        case (RoutePhase.Retained, RoutePhase.Disposed) => true
        case (RoutePhase.Suspended, RoutePhase.Active) => true
        case (RoutePhase.Suspended, RoutePhase.Disposed) => true
        case _ => false
    }
}

private class RouteValue {
    let key: String
    let value: String

    init(key: String, value: String) {
        this.key = key
        this.value = value
    }
}

/**
 * Per-route state owner.
 *
 * Values live here, not in a widget field, so a declarative rebuild keeps them. `release`
 * clears everything exactly once when the route is disposed; a late write is ignored.
 */
public class RouteScope {
    private let entryLocation: RouteLocation
    private var currentPhase: RoutePhase = RoutePhase.Created
    private var released = false
    private let values = ArrayList<RouteValue>()
    private var observer: ?(RoutePhase, RoutePhase) -> Unit = None

    init(location: RouteLocation) {
        this.entryLocation = location
    }

    /** The navigator attaches its lifecycle log after the tree owns the node. */
    func attachObserver(sink: (RoutePhase, RoutePhase) -> Unit): Unit {
        observer = Some(sink)
    }

    public func location(): RouteLocation { entryLocation }

    public func restorationKey(): String { entryLocation.restorationKey }

    public func phase(): RoutePhase { currentPhase }

    public func isReleased(): Bool { released }

    /** Stores one restoration value; ignored after release. */
    public func setValue(key: String, value: String): Unit {
        if (released || key.isEmpty()) { return }
        for (index in 0..values.size) {
            if (values[index].key == key) {
                values[index] = RouteValue(key, value)
                return
            }
        }
        values.add(RouteValue(key, value))
    }

    public func value(key: String): ?String {
        for (pair in values) {
            if (pair.key == key) { return Some(pair.value) }
        }
        None
    }

    public func valueKeys(): Array<String> {
        let keys = ArrayList<String>()
        for (pair in values) {
            keys.add(pair.key)
        }
        keys.toArray()
    }

    /** Applies one lifecycle step. An illegal transition is rejected, not silently taken. */
    func enterPhase(next: RoutePhase): Bool {
        if (released && next != RoutePhase.Disposed) { return false }
        if (next == currentPhase) { return false }
        if (!routePhaseTransitionAllowed(currentPhase, next)) { return false }
        let previous = currentPhase
        currentPhase = next
        match (observer) {
            case Some(report) => report(previous, next)
            case None => ()
        }
        if (next == RoutePhase.Disposed) {
            release()
        }
        true
    }

    /** Terminal: drops values and refuses later writes. Idempotent. */
    public func release(): Unit {
        if (released) { return }
        released = true
        values.clear()
    }
}

/** One immutable route entry. */
public struct RouteEntry {
    public let location: RouteLocation
    public let presentation: RoutePresentation

    public init(location: RouteLocation, presentation!: RoutePresentation = RoutePresentation.Stack) {
        this.location = location
        this.presentation = presentation
    }

    public func restorationKey(): String { location.restorationKey }
}

/** One node in the route tree. Children are ordered; the active child is the last one. */
public class RouteNode {
    public let entry: RouteEntry
    public let scope: RouteScope
    private let parentNode: ?RouteNode
    private let kids = ArrayList<RouteNode>()

    init(entry: RouteEntry, parent!: ?RouteNode = None) {
        this.entry = entry
        this.parentNode = parent
        this.scope = RouteScope(entry.location)
    }

    /** Attaches the navigator's lifecycle log; called once when the node joins the tree. */
    func observe(sink: (RoutePhase, RoutePhase) -> Unit): Unit {
        scope.attachObserver(sink)
    }

    public func location(): RouteLocation { entry.location }

    public func presentation(): RoutePresentation { entry.presentation }

    public func phase(): RoutePhase { scope.phase() }

    public func parent(): ?RouteNode { parentNode }

    public func children(): Array<RouteNode> { kids.toArray() }

    public func childCount(): Int64 { kids.size }

    /** The last child is the visible one; earlier children are covered siblings. */
    public func activeChild(): ?RouteNode {
        if (kids.isEmpty()) { return None }
        Some(kids[kids.size - 1])
    }

    func addChild(node: RouteNode): Unit { kids.add(node) }

    /** The active child is always the last one, so removal is by position. */
    func removeLastChild(): Bool {
        if (kids.isEmpty()) { return false }
        kids.remove(at: kids.size - 1)
        true
    }

    /** Moves one child to the end, making it the active tab. */
    func activateChild(index: Int64): Bool {
        if (index < 0 || index >= kids.size) { return false }
        if (index == kids.size - 1) { return true }
        let chosen = kids[index]
        kids.remove(at: index)
        kids.add(chosen)
        true
    }
}

/** What one navigation call did. */
public enum NavigationResult <: Equatable<NavigationResult> {
    | Applied
    | Unchanged
    | Rejected

    public func code(): Int64 {
        match (this) {
            case Applied => 0
            case Unchanged => 1
            case Rejected => 2
        }
    }

    public operator func ==(other: NavigationResult): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationResult): Bool { !(this == other) }
}

/**
 * Route tree owner for one window.
 *
 * All mutating calls apply the full lifecycle transition before returning, so a caller
 * never observes a half-entered page. Preview transactions (S1) only commit through
 * `BackHandler`'s Commit phase, never through `Update`.
 */
public class ApplicationNavigator {
    private let rootNode: RouteNode
    private let lifecycleLog: ArrayList<String>
    private let observer: ?(String) -> Unit

    public init(root: RouteLocation, presentation!: RoutePresentation = RoutePresentation.Root,
        record!: ?((String) -> Unit) = None) {
        this.lifecycleLog = ArrayList<String>()
        this.observer = record
        let node = RouteNode(RouteEntry(root, presentation: presentation))
        this.rootNode = node
        node.observe({from, to => this.record(root.id, from, to)})
        let _ = node.scope.enterPhase(RoutePhase.Entering)
        let _ = node.scope.enterPhase(RoutePhase.Active)
    }

    private func record(id: String, from: RoutePhase, to: RoutePhase): Unit {
        let line = id + ":" + from.code().toString() + "->" + to.code().toString()
        lifecycleLog.add(line)
        match (observer) {
            case Some(sink) => sink(line)
            case None => ()
        }
    }

    public func root(): RouteNode { rootNode }

    /** Lifecycle lines in the order they happened; diagnostics and tests only. */
    public func lifecycleLines(): Array<String> { lifecycleLog.toArray() }

    /** Root to active leaf. */
    public func activePath(): Array<RouteNode> {
        let path = ArrayList<RouteNode>()
        var node: ?RouteNode = Some(rootNode)
        while (true) {
            match (node) {
                case Some(current) =>
                    path.add(current)
                    node = current.activeChild()
                case None => break
            }
        }
        path.toArray()
    }

    public func current(): RouteNode {
        let path = activePath()
        path[path.size - 1]
    }

    public func currentEntry(): RouteEntry { current().entry }

    public func depth(): Int64 { activePath().size }

    public func canPop(): Bool {
        let path = activePath()
        path.size > 1
    }

    /** Pushes onto the active leaf's stack; the page beneath is covered, not disposed. */
    public func push(location: RouteLocation): NavigationResult {
        let parent = current()
        let node = RouteNode(RouteEntry(location, presentation: RoutePresentation.Stack),
            parent: parent)
        node.observe({from, to => this.record(location.id, from, to)})
        parent.addChild(node)
        let _ = parent.scope.enterPhase(RoutePhase.Leaving)
        let _ = parent.scope.enterPhase(RoutePhase.Covered)
        let _ = node.scope.enterPhase(RoutePhase.Entering)
        let _ = node.scope.enterPhase(RoutePhase.Active)
        NavigationResult.Applied
    }

    /** Pops the active leaf. The revealed parent goes Covered -> Entering -> Active. */
    public func pop(): NavigationResult {
        let path = activePath()
        if (path.size <= 1) { return NavigationResult.Unchanged }
        let node = path[path.size - 1]
        let parent = path[path.size - 2]
        let _ = node.scope.enterPhase(RoutePhase.Leaving)
        let _ = node.scope.enterPhase(RoutePhase.Disposed)
        let _ = parent.removeLastChild()
        let _ = parent.scope.enterPhase(RoutePhase.Entering)
        let _ = parent.scope.enterPhase(RoutePhase.Active)
        NavigationResult.Applied
    }

    /** Replaces the active leaf in place: the old one is disposed, the new one enters. */
    public func replace(location: RouteLocation): NavigationResult {
        let path = activePath()
        if (path.size <= 1) { return NavigationResult.Rejected }
        let node = path[path.size - 1]
        let parent = path[path.size - 2]
        let _ = node.scope.enterPhase(RoutePhase.Leaving)
        let _ = node.scope.enterPhase(RoutePhase.Disposed)
        let _ = parent.removeLastChild()
        let replacement = RouteNode(RouteEntry(location, presentation: node.presentation()),
            parent: parent)
        replacement.observe({from, to => this.record(location.id, from, to)})
        parent.addChild(replacement)
        let _ = replacement.scope.enterPhase(RoutePhase.Entering)
        let _ = replacement.scope.enterPhase(RoutePhase.Active)
        NavigationResult.Applied
    }

    /** Resets to one root page: every child subtree is disposed in child-first order. */
    public func reset(location: RouteLocation): NavigationResult {
        disposeChildren(rootNode)
        let replacement = RouteNode(RouteEntry(location, presentation: RoutePresentation.Stack))
        replacement.observe({from, to => this.record(location.id, from, to)})
        let _ = replacement.scope.enterPhase(RoutePhase.Entering)
        let _ = replacement.scope.enterPhase(RoutePhase.Active)
        // The old root keeps its identity; the new page is pushed as the only child.
        rootNode.addChild(replacement)
        NavigationResult.Applied
    }

    private func disposeChildren(node: RouteNode): Unit {
        while (node.childCount() > 0) {
            let children = node.children()
            let child = children[children.size - 1]
            disposeChildren(child)
            let _ = child.scope.enterPhase(RoutePhase.Leaving)
            let _ = child.scope.enterPhase(RoutePhase.Disposed)
            let _ = node.removeLastChild()
        }
    }

    /** Presents a modal or sheet above the active leaf. The parent stays active. */
    public func present(location: RouteLocation,
        presentation!: RoutePresentation = RoutePresentation.Modal): NavigationResult {
        if (presentation != RoutePresentation.Modal && presentation != RoutePresentation.Sheet) {
            return NavigationResult.Rejected
        }
        let parent = current()
        let node = RouteNode(RouteEntry(location, presentation: presentation),
            parent: parent)
        node.observe({from, to => this.record(location.id, from, to)})
        parent.addChild(node)
        let _ = node.scope.enterPhase(RoutePhase.Entering)
        let _ = node.scope.enterPhase(RoutePhase.Active)
        NavigationResult.Applied
    }

    /** Dismisses the active modal or sheet; returns Unchanged when the leaf is a page. */
    public func dismiss(): NavigationResult {
        let leaf = current()
        if (leaf.presentation() != RoutePresentation.Modal &&
            leaf.presentation() != RoutePresentation.Sheet) {
            return NavigationResult.Unchanged
        }
        let parent = match (leaf.parent()) {
            case Some(value) => value
            case None => return NavigationResult.Unchanged
        }
        let _ = leaf.scope.enterPhase(RoutePhase.Leaving)
        let _ = leaf.scope.enterPhase(RoutePhase.Disposed)
        let _ = parent.removeLastChild()
        NavigationResult.Applied
    }

    /** Adds one tab page beside the existing ones; the new tab becomes active. */
    public func addTab(location: RouteLocation): NavigationResult {
        // Tabs are siblings: attach to the existing tab host, not to the active leaf.
        let parent = match (tabHost()) {
            case Some(host) => host
            case None => current()
        }
        let node = RouteNode(RouteEntry(location, presentation: RoutePresentation.Tab),
            parent: parent)
        node.observe({from, to => this.record(location.id, from, to)})
        parent.addChild(node)
        let _ = node.scope.enterPhase(RoutePhase.Entering)
        let _ = node.scope.enterPhase(RoutePhase.Active)
        NavigationResult.Applied
    }

    /** Activates one tab by route id; its own stack becomes the active path again. */
    public func selectTab(id: String): NavigationResult {
        match (tabHost()) {
            case Some(host) =>
                let children = host.children()
                for (index in 0..children.size) {
                    if (children[index].location().id == id) {
                        if (!host.activateChild(index)) { return NavigationResult.Rejected }
                        return NavigationResult.Applied
                    }
                }
                NavigationResult.Rejected
            case None => NavigationResult.Rejected
        }
    }

    /** Deepest node on the active path that owns tab children. */
    private func tabHost(): ?RouteNode {
        var host: ?RouteNode = None
        for (node in activePath()) {
            for (child in node.children()) {
                if (child.presentation() == RoutePresentation.Tab) {
                    host = Some(node)
                    break
                }
            }
        }
        host
    }

    /** One Back step: dismiss a modal/sheet, else pop the stack, else report unhandled. */
    public func back(): BackDisposition {
        let leaf = current()
        if (leaf.presentation() == RoutePresentation.Modal ||
            leaf.presentation() == RoutePresentation.Sheet) {
            return if (dismiss() == NavigationResult.Applied) {
                BackDisposition.Consumed
            } else {
                BackDisposition.Unhandled
            }
        }
        if (!canPop()) { return BackDisposition.Unhandled }
        return if (pop() == NavigationResult.Applied) {
            BackDisposition.Consumed
        } else {
            BackDisposition.Unhandled
        }
    }

    /** Applies one validated deep-link request in its declared mode. */
    public func apply(request: NavigationRequest): NavigationResult {
        match (request.mode) {
            case NavigationLinkMode.Push => push(request.location)
            case NavigationLinkMode.Replace => replace(request.location)
            case NavigationLinkMode.Reset => reset(request.location)
        }
    }

    /**
     * Back handler for `ApplicationBackController`.
     *
     * `Begin` (a non-predictive source such as Escape or a system callback) navigates
     * immediately; `Commit` (a preview transaction) navigates when the gesture settles;
     * `Cancel` does nothing, so a half-completed swipe leaves the route untouched.
     */
    public func backHandler(): BackHandler {
        CallbackBackHandler(
            canHandle: {intent =>
                if (intent.kind != InteractionKind.NavigateBack) { false } else { this.canGoBack() }
            },
            handle: {intent =>
                match (intent.phase) {
                    case InteractionPhase.Begin => this.back()
                    case InteractionPhase.Commit => this.back()
                    case _ => BackDisposition.Consumed
                }
            }
        )
    }

    public func canGoBack(): Bool {
        let leaf = current()
        if (leaf.presentation() == RoutePresentation.Modal ||
            leaf.presentation() == RoutePresentation.Sheet) {
            return true
        }
        canPop()
    }
}
