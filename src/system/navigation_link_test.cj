package chui.system

import chui.core.{ApplicationNavigator, NavigationCapability, NavigationLinkMode,
    NavigationRequest, NavigationResult, RouteLocation}

/*
 * S4 acceptance: exact deep-link route targets and the provider Back capability contract.
 */

private func navManifest(deepLinks!: Array<AppDeepLinkRoute> = []): ApplicationManifest {
    ApplicationManifest(
        AppIdentity("Demo", "dev.example.demo", "1.0.0"),
        actions: [AppAction("app.settings", "Settings")],
        deepLinks: deepLinks
    )
}

private class NavCounter {
    var value: Int64 = 0
}

/** A provider that only adds the optional Back capability; every other call is delegated. */
private class NavAwareProvider <: SystemShellProvider & SystemShellNavigationProvider {
    private let inner = HeadlessSystemShellProvider()

    public func state(surface: SystemSurface): SystemSurfaceState { inner.state(surface) }

    public func registerAction(action: AppAction): SystemShellResult { inner.registerAction(action) }

    public func setApplicationMenu(menu: AppMenuBar): SystemShellResult {
        inner.setApplicationMenu(menu)
    }

    public func setStatusItem(item: AppStatusItem): SystemShellResult {
        inner.setStatusItem(item)
    }

    public func notificationPermission(): NotificationPermissionState {
        inner.notificationPermission()
    }

    public func requestNotificationPermission(): SystemShellResult {
        inner.requestNotificationPermission()
    }

    public func notify(notification: SystemNotification): SystemShellResult {
        inner.notify(notification)
    }

    public func registerDeepLink(route: AppDeepLinkRoute): SystemShellResult {
        inner.registerDeepLink(route)
    }

    public func readSetting(key: String): ?AppSettingValue { inner.readSetting(key) }

    public func writeSetting(key: String, value: AppSettingValue): SystemShellResult {
        inner.writeSetting(key, value)
    }

    public func navigationCapability(): NavigationCapability {
        NavigationCapability.TouchFallback
    }
}

@Test
func navigationLinkResolvesExactUrisOnly(): Unit {
    let shell = ApplicationShell(navManifest())
    let link = NavigationRequest("demo://app/library", RouteLocation("library"),
        NavigationLinkMode.Push)
    @Expect(shell.registerNavigationLink(link).ok())

    @Expect(shell.resolveDeepLink("demo://app/library").isSome())
    // No prefix, wildcard or implicit construction.
    @Expect(shell.resolveDeepLink("demo://app/library/extra").isNone())
    @Expect(shell.resolveDeepLink("demo://app").isNone())
    // Duplicate registration and an empty route id are rejected.
    @Expect(!shell.registerNavigationLink(link).ok())
    @Expect(!shell.registerNavigationLink(NavigationRequest("demo://app/other",
        RouteLocation(""), NavigationLinkMode.Push)).ok())
}

@Test
func navigationLinkModesDriveTheRouteTree(): Unit {
    let navigator = ApplicationNavigator(RouteLocation("home"))
    @Expect(navigator.apply(NavigationRequest("demo://app/library",
        RouteLocation("library"), NavigationLinkMode.Push)), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "library")

    @Expect(navigator.apply(NavigationRequest("demo://app/player",
        RouteLocation("player"), NavigationLinkMode.Replace)), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "player")
    @Expect(navigator.depth(), Int64(2))

    @Expect(navigator.apply(NavigationRequest("demo://app/home",
        RouteLocation("home"), NavigationLinkMode.Reset)), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "home")
    @Expect(navigator.depth(), Int64(2))
}

@Test
func legacyActionDeepLinksKeepTheirBehaviour(): Unit {
    let shell = ApplicationShell(navManifest(deepLinks: [
        AppDeepLinkRoute("demo://app/settings", "app.settings")
    ]))
    let invoked = NavCounter()
    @Expect(shell.registerAction(AppAction("app.settings", "Settings"),
        { => invoked.value += 1 }).ok())
    @Expect(shell.projectDeepLinks().ok())

    // The route resolver ignores action links; the old path still invokes the action.
    @Expect(shell.resolveDeepLink("demo://app/settings").isNone())
    @Expect(shell.handleDeepLink("demo://app/settings").ok())
    @Expect(invoked.value, Int64(1))
}

@Test
func backCapabilityIsExplicitAndProviderOwned(): Unit {
    // An old provider that does not implement the optional interface reports Unsupported.
    @Expect(ApplicationShell(navManifest()).navigationCapability(), NavigationCapability.Unsupported)

    let shell = ApplicationShell(navManifest(), provider: NavAwareProvider())
    @Expect(shell.navigationCapability(), NavigationCapability.TouchFallback)
    @Expect(NavigationCapability.TouchFallback.name(), "touch-fallback")
    @Expect(NavigationCapability.NativePredictiveBack != NavigationCapability.TouchFallback)
}
