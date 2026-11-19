package chui.core

/*
 * Deep-link entry and platform Back capability (S4).
 *
 * An external URI can address a route instead of an action. Matching stays exact: no
 * prefix, wildcard or implicit route construction. The shell keeps returning actions for
 * existing deep links; the application decides whether a request pushes, replaces or
 * resets the tree.
 */

/** How a deep link enters the route tree. */
public enum NavigationLinkMode <: Equatable<NavigationLinkMode> {
    | Push
    | Replace
    | Reset

    public func code(): Int64 {
        match (this) {
            case Push => 0
            case Replace => 1
            case Reset => 2
        }
    }

    public func name(): String {
        match (this) {
            case Push => "push"
            case Replace => "replace"
            case Reset => "reset"
        }
    }

    public operator func ==(other: NavigationLinkMode): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationLinkMode): Bool { !(this == other) }
}

/** One validated external entry: exact URI to one route, in one mode. */
public struct NavigationRequest <: Equatable<NavigationRequest> {
    public let uri: String
    public let location: RouteLocation
    public let mode: NavigationLinkMode

    public init(uri: String, location: RouteLocation, mode: NavigationLinkMode) {
        this.uri = uri
        this.location = location
        this.mode = mode
    }

    public operator func ==(other: NavigationRequest): Bool {
        uri == other.uri && location == other.location && mode == other.mode
    }

    public operator func !=(other: NavigationRequest): Bool { !(this == other) }
}

/**
 * What the host can do for Back. A platform row is closed only by real host evidence:
 * source-only or headless proof cannot promote a capability.
 */
public enum NavigationCapability <: Equatable<NavigationCapability> {
    /** The system provides predictive Back progress (for example Android). */
    | NativePredictiveBack
    /** The host drives an interactive transition and reports progress. */
    | HostInteractiveTransition
    /** No system Back: CangHui's touch edge recognizer is the route. */
    | TouchFallback
    /** Desktop keyboard and mouse bindings only. */
    | KeyboardAndMouse
    /** Nothing is wired; Back from this host is unsupported. */
    | Unsupported

    public func code(): Int64 {
        match (this) {
            case NativePredictiveBack => 0
            case HostInteractiveTransition => 1
            case TouchFallback => 2
            case KeyboardAndMouse => 3
            case Unsupported => 4
        }
    }

    public func name(): String {
        match (this) {
            case NativePredictiveBack => "native-predictive-back"
            case HostInteractiveTransition => "host-interactive-transition"
            case TouchFallback => "touch-fallback"
            case KeyboardAndMouse => "keyboard-and-mouse"
            case Unsupported => "unsupported"
        }
    }

    public operator func ==(other: NavigationCapability): Bool { this.code() == other.code() }

    public operator func !=(other: NavigationCapability): Bool { !(this == other) }
}
