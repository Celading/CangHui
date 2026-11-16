package chui.host

/**
 * Reduced-motion preference reported by the platform host.
 *
 * CangHui does not read OS settings itself: a host that knows the platform switch
 * (macOS `NSWorkspace.accessibilityDisplayShouldReduceMotion`, Windows
 * `SPI_GETCLIENTAREAANIMATION`, GNOME `enable-animations`) reports it here so the
 * policy stays testable and transport-free.
 */
public enum SystemMotionPreference <: Equatable<SystemMotionPreference> {
    | Standard
    | Reduced
    | Unspecified

    public operator func ==(other: SystemMotionPreference): Bool {
        systemMotionPreferenceName(this) == systemMotionPreferenceName(other)
    }

    public operator func !=(other: SystemMotionPreference): Bool {
        !(this == other)
    }
}

public func systemMotionPreferenceName(preference: SystemMotionPreference): String {
    match (preference) {
        case SystemMotionPreference.Standard => "standard"
        case SystemMotionPreference.Reduced => "reduced"
        case SystemMotionPreference.Unspecified => "unspecified"
    }
}

/**
 * Resolves the effective reduced-motion flag.
 *
 * An application override always wins, because a product may deliberately keep
 * motion for a specific surface; otherwise only an explicit system "reduced"
 * turns motion off. `Unspecified` never silently flips a product into reduced mode.
 */
public func resolveReduceMotion(system: SystemMotionPreference, override!: ?Bool = None<Bool>): Bool {
    match (override) {
        case Some(value) => value
        case None =>
            match (system) {
                case SystemMotionPreference.Reduced => true
                case SystemMotionPreference.Standard => false
                case SystemMotionPreference.Unspecified => false
            }
    }
}
