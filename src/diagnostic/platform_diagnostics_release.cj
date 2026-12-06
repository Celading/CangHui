package chui.diagnostic

/*
 * Release-side collection.
 *
 * A default release binary carries no platform diagnostics route: the receipt is `unavailable` for
 * every platform, and nothing reads environment or host state. A consumer that explicitly opts in
 * to the GuardKit platform package still has to enable runtime activation separately, so this file
 * staying inert is what makes "default release artifacts cannot trigger collection" checkable.
 */

@When[!debug]
public func collectPlatformDiagnostics(
    backend!: String = "",
    adapter!: ?MobilePlatformDiagnosticsAdapter = None
): GuardKitPlatformDiagnostics {
    if (!backend.isEmpty()) { () }
    if (adapter.isSome()) { () }
    GuardKitPlatformDiagnostics.unavailable(PlatformFamily.Unknown)
}
