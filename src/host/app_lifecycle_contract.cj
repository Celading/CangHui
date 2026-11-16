package chui.host

/**
 * Lifecycle transitions a host adapter may report.
 *
 * The table is intentionally permissive only where the platforms agree; a host
 * that reports an illegal edge has a bug, not a different platform style.
 * Re-reporting the current state is allowed so idempotent notifications work.
 */
public func appLifecycleTransitionAllowed(from: AppLifecycleState, to: AppLifecycleState): Bool {
    if (from == to) { return true }
    match (from) {
        case AppLifecycleState.Launching =>
            match (to) {
                case AppLifecycleState.Active => true
                case AppLifecycleState.Inactive => true
                case AppLifecycleState.Background => true
                case AppLifecycleState.Terminating => true
                case _ => false
            }
        case AppLifecycleState.Active =>
            match (to) {
                case AppLifecycleState.Inactive => true
                case AppLifecycleState.Background => true
                case AppLifecycleState.Terminating => true
                case _ => false
            }
        case AppLifecycleState.Inactive =>
            match (to) {
                case AppLifecycleState.Active => true
                case AppLifecycleState.Background => true
                case AppLifecycleState.Suspended => true
                case AppLifecycleState.Terminating => true
                case _ => false
            }
        case AppLifecycleState.Background =>
            match (to) {
                case AppLifecycleState.Active => true
                case AppLifecycleState.Inactive => true
                case AppLifecycleState.Suspended => true
                case AppLifecycleState.Terminating => true
                case _ => false
            }
        case AppLifecycleState.Suspended =>
            match (to) {
                case AppLifecycleState.Background => true
                case AppLifecycleState.Active => true
                case AppLifecycleState.Terminating => true
                case _ => false
            }
        case AppLifecycleState.Terminating => false
    }
}

/** Throws `IllegalArgumentException` for a transition the host must not report. */
public func validateAppLifecycleTransition(from: AppLifecycleState, to: AppLifecycleState): Unit {
    if (!appLifecycleTransitionAllowed(from, to)) {
        throw IllegalArgumentException(
            "illegal lifecycle transition ${appLifecycleStateName(from)} -> ${appLifecycleStateName(to)}")
    }
}
