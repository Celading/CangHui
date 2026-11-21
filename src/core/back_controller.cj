package chui.core

import std.collection.ArrayList

/*
 * Back arbitration.
 *
 * Back is one `InteractionIntent` (kind `NavigateBack`) with four phases. The controller
 * picks exactly one owner, gives it a transaction, and lets it preview progress without
 * touching durable state. The owner commits once or cancels; the controller rejects
 * duplicates and anything arriving from a stale surface or lifecycle epoch.
 *
 * The controller is UI-owner-thread only, like `ApplicationShell` and `UiContext`.
 */

/** What happened to one intent. */
public enum BackDisposition <: Equatable<BackDisposition> {
    /** Nobody claimed it; the caller may fall through to its own platform handling. */
    | Unhandled
    /** A handler claimed and settled it. */
    | Consumed
    /** Nobody claimed it and the policy allows the root to close the application. */
    | RequestClose
    /** Stale epoch/generation, a duplicate settle, or a disabled input origin. */
    | Rejected

    /** Stable ordinal; equality compares this, not the declaration syntax. */
    public func code(): Int64 {
        match (this) {
            case Unhandled => 0
            case Consumed => 1
            case RequestClose => 2
            case Rejected => 3
        }
    }

    public operator func ==(other: BackDisposition): Bool {
        this.code() == other.code()
    }

    public operator func !=(other: BackDisposition): Bool { !(this == other) }
}

/** One priority-ordered participant. Implementations must not keep state across frames. */
public interface BackHandler {
    /** Cheap check before a preview starts; must not mutate anything. */
    func canHandle(intent: InteractionIntent): Bool
    /** `Begin` starts a preview, `Commit` performs the route change, `Cancel` restores. */
    func handle(intent: InteractionIntent): BackDisposition
}

/** Default priorities. Overlay wins, then the focused editor, then page-local handling. */
public let BACK_PRIORITY_OVERLAY: Int64 = 1000
public let BACK_PRIORITY_EDITING: Int64 = 900
public let BACK_PRIORITY_PAGE: Int64 = 800
public let BACK_PRIORITY_CHILD_NAVIGATOR: Int64 = 700
public let BACK_PRIORITY_PARENT_NAVIGATOR: Int64 = 600
public let BACK_PRIORITY_ROOT: Int64 = 0

/**
 * Navigation kinds a preview transaction can carry.
 *
 * These are the reversible ones: a gesture can drive them forward and back, so a preview is
 * meaningful and a cancelled preview has somewhere to return to. Everything else settles on
 * `Begin` and never owns progress.
 */
public func isReversibleNavigation(kind: InteractionKind): Bool {
    match (kind) {
        case InteractionKind.NavigateBack | InteractionKind.NavigateForward => true
        case _ => false
    }
}

private class BackRegistration {    let token: String
    let name: String
    let priority: Int64
    let sequence: Int64
    let handler: BackHandler

    init(token: String, name: String, priority: Int64, sequence: Int64, handler: BackHandler) {
        this.token = token
        this.name = name
        this.priority = priority
        this.sequence = sequence
        this.handler = handler
    }
}

/**
 * One preview transaction. `update` only moves visual progress; `commit` is the single
 * point where the handler may change the route or release a scope, and it runs once.
 */
public class BackTransaction {
    private let controller: ApplicationBackController
    private let handler: BackHandler
    private let intent: InteractionIntent
    let serial: Int64
    private var currentProgress: Float32 = 0.0
    private var settled = false
    private var outcome = BackDisposition.Unhandled

    init(controller: ApplicationBackController, handler: BackHandler, intent: InteractionIntent,
        serial: Int64) {
        this.controller = controller
        this.handler = handler
        this.intent = intent
        this.serial = serial
    }

    public func isSettled(): Bool { settled }

    public func progress(): Float32 { currentProgress }

    public func result(): BackDisposition { outcome }

    /** Preview only. Ignored after settle or when the owning surface went stale. */
    public func update(progress: Float32): Unit {
        if (settled || controller.isStale(intent)) { return }
        currentProgress = if (progress < 0.0) { 0.0 } else if (progress > 1.0) { 1.0 } else { progress }
    }

    /** Exactly-once. A second call returns the first outcome and does not re-run the handler. */
    public func commit(): BackDisposition {
        if (settled) { return outcome }
        settled = true
        if (controller.isStale(intent)) {
            outcome = BackDisposition.Rejected
            return outcome
        }
        outcome = handler.handle(intent.withPhase(InteractionPhase.Commit, progress: 1.0))
        controller.releaseTransaction(this)
        outcome
    }

    /** Restores the visual state. Safe to call after commit; it then does nothing. */
    public func cancel(): Unit {
        if (settled) { return }
        settled = true
        if (!controller.isStale(intent)) {
            let _ = handler.handle(intent.withPhase(InteractionPhase.Cancel, progress: 0.0))
        }
        outcome = BackDisposition.Unhandled
        controller.releaseTransaction(this)
    }

    /**
     * A host lifecycle or surface change voids the preview: the handler still gets the
     * Cancel phase so it can restore visuals, but the transaction can never commit and a
     * later `commit()` reports `Rejected` instead of pretending it succeeded.
     */
    func abandon(): Unit {
        if (settled) { return }
        settled = true
        let _ = handler.handle(intent.withPhase(InteractionPhase.Cancel, progress: 0.0))
        outcome = BackDisposition.Rejected
        controller.releaseTransaction(this)
    }
}

/**
 * Application-scoped Back arbitration.
 *
 * Order is priority (descending) then registration order (ascending), so an overlay
 * registered later still beats a page registered earlier only through its priority,
 * never through registration timing alone.
 */
public class ApplicationBackController {
    public var policy: BackInputPolicy
    private var handlers = ArrayList<BackRegistration>()
    private var nextSequence: Int64 = 1
    private var nextToken: Int64 = 1
    private var nextSerial: Int64 = 1
    private var lifecycleEpoch: Int64
    private var surfaceGeneration: UInt64
    private var openTransaction: ?BackTransaction = None

    public init(
        policy!: BackInputPolicy = BackInputPolicy.mobile(),
        lifecycleEpoch!: Int64 = 0,
        surfaceGeneration!: UInt64 = 0
    ) {
        this.policy = policy
        this.lifecycleEpoch = lifecycleEpoch
        this.surfaceGeneration = surfaceGeneration
    }

    /** Bumped by the host on attach/detach or a new lifecycle; older intents become stale. */
    public func setLifecycleEpoch(epoch: Int64): Unit {
        if (epoch != lifecycleEpoch) {
            lifecycleEpoch = epoch
            abandonOpenTransaction()
        }
    }

    public func lifecycleEpochValue(): Int64 { lifecycleEpoch }

    /** Bumped when the native surface is replaced; older intents become stale. */
    public func setSurfaceGeneration(generation: UInt64): Unit {
        if (generation != surfaceGeneration) {
            surfaceGeneration = generation
            abandonOpenTransaction()
        }
    }

    /** Voids any preview that belongs to the previous lifecycle epoch or surface. */
    private func abandonOpenTransaction(): Unit {
        match (openTransaction) {
            case Some(previous) => previous.abandon()
            case None => ()
        }
        openTransaction = None
    }

    public func surfaceGenerationValue(): UInt64 { surfaceGeneration }

    /** Registers a handler. The returned token is the only way to unregister it. */
    public func register(handler: BackHandler, priority!: Int64 = BACK_PRIORITY_PAGE,
        name!: String = ""): String {
        let token = controllerToken()
        handlers.add(BackRegistration(token, name, priority, nextSequence, handler))
        nextSequence += 1
        token
    }

    /** Unknown tokens are ignored, so a double unregister is harmless. */
    public func unregister(token: String): Unit {
        var index = -1
        for (i in 0..handlers.size) {
            if (handlers[i].token == token) {
                index = i
                break
            }
        }
        if (index >= 0) {
            handlers.remove(at: index)
        }
    }

    public func handlerCount(): Int64 { handlers.size }

    /** Names in dispatch order; diagnostics only. */
    public func handlerOrder(): Array<String> {
        let ordered = orderedRegistrations()
        let names = ArrayList<String>()
        for (registration in ordered) {
            names.add(if (registration.name.isEmpty()) { registration.token } else { registration.name })
        }
        names.toArray()
    }

    /** True when a Begin intent from this surface/epoch would be rejected. */
    public func isStale(intent: InteractionIntent): Bool {
        intent.lifecycleEpoch != lifecycleEpoch || intent.surfaceGeneration != surfaceGeneration
    }

    /**
     * Dispatches one intent to its owner.
     *
     * `Begin` selects the owner and returns whatever it reports. `Update`, `Commit` and
     * `Cancel` are only meaningful through the transaction that `beginPreview` returned;
     * without one they are rejected so a late raw event cannot pop a page.
     */
    public func dispatch(intent: InteractionIntent): BackDisposition {
        if (isStale(intent)) { return BackDisposition.Rejected }
        if (!policy.allows(intent.origin)) { return BackDisposition.Unhandled }
        match (intent.phase) {
            case InteractionPhase.Begin =>
                match (selectHandler(intent)) {
                    case Some(registration) =>
                        let result = registration.handler.handle(intent)
                        if (result == BackDisposition.Consumed) {
                            return BackDisposition.Consumed
                        }
                        return result
                    case None =>
                        return if (policy.allowRootClose) { BackDisposition.RequestClose } else {
                            BackDisposition.Unhandled
                        }
                }
            case _ =>
                return BackDisposition.Rejected
        }
    }

    /**
     * Starts a preview transaction. Returns `None` when no handler claims the intent, so
     * the caller plays no transition and leaves the platform behaviour untouched.
     */
    public func beginPreview(intent: InteractionIntent): ?BackTransaction {
        if (isStale(intent)) { return None }
        if (!policy.allows(intent.origin)) { return None }
        if (intent.phase != InteractionPhase.Begin) { return None }
        match (selectHandler(intent)) {
            case Some(registration) =>
                match (openTransaction) {
                    case Some(previous) => previous.cancel(); openTransaction = None
                    case None => ()
                }
                let transaction = BackTransaction(this, registration.handler, intent, nextSerial)
                nextSerial += 1
                openTransaction = transaction
                Some(transaction)
            case None => None
        }
    }

    func releaseTransaction(transaction: BackTransaction): Unit {
        match (openTransaction) {
            case Some(value) => if (value.serial == transaction.serial) { openTransaction = None }
            case None => ()
        }
    }

    /** The single Back intent helper hosts use for non-predictive sources. */
    public func dispatchBack(
        origin: InteractionOrigin,
        lifecycleEpoch!: Int64,
        surfaceGeneration!: UInt64
    ): BackDisposition {
        dispatch(InteractionIntent(
            InteractionKind.NavigateBack,
            origin,
            InteractionPhase.Begin,
            surfaceGeneration: surfaceGeneration,
            lifecycleEpoch: lifecycleEpoch
        ))
    }

    /** Preview-capable sources use this instead of `dispatchBack`. */
    public func beginBackPreview(
        origin: InteractionOrigin,
        progress!: Float32 = 0.0,
        pointerId!: UInt64 = 0,
        lifecycleEpoch!: Int64,
        surfaceGeneration!: UInt64
    ): ?BackTransaction {
        beginNavigationPreview(InteractionKind.NavigateBack, origin,
            progress: progress, pointerId: pointerId,
            lifecycleEpoch: lifecycleEpoch, surfaceGeneration: surfaceGeneration)
    }

    /**
     * Preview-capable sources for any reversible navigation, not just Back.
     *
     * Forward needs the same protection the Back transaction has — one owner, an exactly-once
     * settle, and rejection of anything stamped with a replaced surface or an older lifecycle.
     * Encoding it as `NavigateBack` to reuse that machinery would misroute it to Back handlers,
     * so the kind travels with the intent and handler selection sees it.
     *
     * Only reversible navigation kinds are accepted. `Activate`, `Submit`, `Dismiss` and
     * `MoveFocus` are not progress-driven, and a preview of them would be a category error;
     * they get `None` rather than a transaction that cannot mean anything.
     */
    public func beginNavigationPreview(
        kind: InteractionKind,
        origin: InteractionOrigin,
        progress!: Float32 = 0.0,
        pointerId!: UInt64 = 0,
        lifecycleEpoch!: Int64,
        surfaceGeneration!: UInt64
    ): ?BackTransaction {
        if (!isReversibleNavigation(kind)) { return None }
        return beginPreview(InteractionIntent(
            kind,
            origin,
            InteractionPhase.Begin,
            progress: progress,
            pointerId: pointerId,
            surfaceGeneration: surfaceGeneration,
            lifecycleEpoch: lifecycleEpoch
        ))
    }

    /** The single intent helper hosts use for a non-predictive navigation of any kind. */
    public func dispatchNavigation(
        kind: InteractionKind,
        origin: InteractionOrigin,
        lifecycleEpoch!: Int64,
        surfaceGeneration!: UInt64
    ): BackDisposition {
        dispatch(InteractionIntent(
            kind,
            origin,
            InteractionPhase.Begin,
            surfaceGeneration: surfaceGeneration,
            lifecycleEpoch: lifecycleEpoch
        ))
    }

    private func controllerToken(): String {
        let token = "back-" + nextToken.toString()
        nextToken += 1
        token
    }

    private func selectHandler(intent: InteractionIntent): ?BackRegistration {
        var best: ?BackRegistration = None
        for (registration in orderedRegistrations()) {
            if (registration.handler.canHandle(intent)) {
                best = registration
                break
            }
        }
        best
    }

    private func orderedRegistrations(): Array<BackRegistration> {
        let ordered = ArrayList<BackRegistration>()
        for (registration in handlers) {
            var inserted = false
            for (i in 0..ordered.size) {
                let other = ordered[i]
                if (registration.priority > other.priority ||
                    (registration.priority == other.priority &&
                        registration.sequence < other.sequence)) {
                    ordered.add(registration, at: i)
                    inserted = true
                    break
                }
            }
            if (!inserted) {
                ordered.add(registration)
            }
        }
        ordered.toArray()
    }
}

/**
 * Convenience handler for a closure pair, so an app can register a page-local owner
 * without declaring a class.
 */
public class CallbackBackHandler <: BackHandler {
    private let claimed: (InteractionIntent) -> Bool
    private let acted: (InteractionIntent) -> BackDisposition

    public init(
        canHandle!: (InteractionIntent) -> Bool,
        handle!: (InteractionIntent) -> BackDisposition
    ) {
        this.claimed = canHandle
        this.acted = handle
    }

    public func canHandle(intent: InteractionIntent): Bool { claimed(intent) }

    public func handle(intent: InteractionIntent): BackDisposition { acted(intent) }
}
