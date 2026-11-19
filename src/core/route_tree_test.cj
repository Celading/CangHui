package chui.core

/*
 * S2 acceptance: route tree, route scopes, page lifecycle, tabs, modals and the
 * navigator's Back handler.
 */

private func routeLocation(id: String, restoration!: String = ""): RouteLocation {
    RouteLocation(id, restorationKey: restoration)
}

@Test
func routePushAndPopApplyOrderedLifecycle(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    @Expect(navigator.lifecycleLines(), ["home:0->1", "home:1->2"])
    @Expect(navigator.depth(), Int64(1))

    @Expect(navigator.push(routeLocation("detail")), NavigationResult.Applied)
    @Expect(navigator.lifecycleLines(), [
        "home:0->1", "home:1->2",
        "home:2->3", "home:3->4", "detail:0->1", "detail:1->2",
    ])
    @Expect(navigator.currentEntry().location.id, "detail")
    @Expect(navigator.canPop())

    @Expect(navigator.pop(), NavigationResult.Applied)
    @Expect(navigator.lifecycleLines(), [
        "home:0->1", "home:1->2",
        "home:2->3", "home:3->4", "detail:0->1", "detail:1->2",
        "detail:2->3", "detail:3->7", "home:4->1", "home:1->2",
    ])
    @Expect(navigator.currentEntry().location.id, "home")
    // A root page cannot pop.
    @Expect(navigator.pop(), NavigationResult.Unchanged)
}

@Test
func routeScopeSurvivesCoverAndReleasesOnDispose(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    let homeScope = navigator.current().scope
    homeScope.setValue("scroll", "420")

    @Expect(navigator.push(routeLocation("detail")), NavigationResult.Applied)
    let detailScope = navigator.current().scope
    detailScope.setValue("draft", "hello")
    @Expect(navigator.current().phase(), RoutePhase.Active)

    // Covered is not disposed: state is retained.
    @Expect(navigator.pop(), NavigationResult.Applied)
    @Expect(homeScope.phase(), RoutePhase.Active)
    @Expect(homeScope.value("scroll"), Some("420"))

    // The popped route is released and refuses later writes.
    @Expect(detailScope.isReleased())
    @Expect(detailScope.valueKeys().isEmpty())
    detailScope.setValue("late", "value")
    @Expect(detailScope.value("late").isNone())
}

@Test
func routeReplaceDisposesTheOldLeaf(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    @Expect(navigator.push(routeLocation("list")), NavigationResult.Applied)
    let old = navigator.current().scope

    @Expect(navigator.replace(routeLocation("detail")), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "detail")
    @Expect(old.isReleased())
    @Expect(navigator.depth(), Int64(2))

    // Replacing the root has no leaf to replace.
    let rootOnly = ApplicationNavigator(routeLocation("home"))
    @Expect(rootOnly.replace(routeLocation("other")), NavigationResult.Rejected)
}

@Test
func routeResetDisposesEveryChild(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    @Expect(navigator.push(routeLocation("a")), NavigationResult.Applied)
    let first = navigator.current().scope
    @Expect(navigator.push(routeLocation("b")), NavigationResult.Applied)
    let second = navigator.current().scope

    @Expect(navigator.reset(routeLocation("fresh")), NavigationResult.Applied)
    @Expect(first.isReleased())
    @Expect(second.isReleased())
    @Expect(navigator.currentEntry().location.id, "fresh")
    @Expect(navigator.depth(), Int64(2))
}

@Test
func routeModalDismissesBeforeTheStack(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    @Expect(navigator.push(routeLocation("detail")), NavigationResult.Applied)
    @Expect(navigator.present(routeLocation("confirm")), NavigationResult.Applied)
    @Expect(navigator.current().presentation(), RoutePresentation.Modal)
    let modal = navigator.current().scope

    // Back closes the modal first; the page underneath is still the same instance.
    @Expect(navigator.back(), BackDisposition.Consumed)
    @Expect(modal.isReleased())
    @Expect(navigator.currentEntry().location.id, "detail")

    @Expect(navigator.back(), BackDisposition.Consumed)
    @Expect(navigator.currentEntry().location.id, "home")
    @Expect(navigator.back(), BackDisposition.Unhandled)
}

@Test
func routeTabsKeepIndependentStacks(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    @Expect(navigator.addTab(routeLocation("lib-a")), NavigationResult.Applied)
    @Expect(navigator.addTab(routeLocation("lib-b")), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "lib-b")

    // Push inside the second tab.
    @Expect(navigator.push(routeLocation("album")), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "album")

    // Switch back to the first tab: its own leaf is visible again.
    @Expect(navigator.selectTab("lib-a"), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "lib-a")

    // Switch forward: the second tab still has its pushed page on top.
    @Expect(navigator.selectTab("lib-b"), NavigationResult.Applied)
    @Expect(navigator.currentEntry().location.id, "album")
}

@Test
func routeBackHandlerCommitsOnceAndCancelsCleanly(): Unit {
    let navigator = ApplicationNavigator(routeLocation("home"))
    let controller = ApplicationBackController()
    controller.register(navigator.backHandler(), priority: BACK_PRIORITY_CHILD_NAVIGATOR,
        name: "navigator")

    // Root Back: nobody can consume it.
    @Expect(controller.dispatchBack(InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Unhandled)

    @Expect(navigator.push(routeLocation("detail")), NavigationResult.Applied)

    // A non-predictive source navigates on Begin.
    @Expect(controller.dispatchBack(InteractionOrigin.Keyboard, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Unhandled)
    controller.policy = BackInputPolicy(keyboard: true)
    @Expect(controller.dispatchBack(InteractionOrigin.Keyboard, lifecycleEpoch: 0, surfaceGeneration: 0),
        BackDisposition.Consumed)
    @Expect(navigator.currentEntry().location.id, "home")

    // A preview that commits pops exactly once.
    @Expect(navigator.push(routeLocation("detail2")), NavigationResult.Applied)
    let before = navigator.lifecycleLines().size
    @Expect(navigator.canGoBack())
    @Expect(navigator.canPop())
    let transaction = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0)
    @Expect(transaction.isSome())
    transaction.getOrThrow().update(0.5)
    @Expect(navigator.currentEntry().location.id, "detail2")
    @Expect(transaction.getOrThrow().commit(), BackDisposition.Consumed)
    @Expect(navigator.currentEntry().location.id, "home")
    let disposedLines = navigator.lifecycleLines().size - before
    @Expect(disposedLines, Int64(4))

    // A cancelled preview leaves the route untouched.
    @Expect(navigator.push(routeLocation("detail3")), NavigationResult.Applied)
    let cancelled = controller.beginBackPreview(
        InteractionOrigin.Touch, lifecycleEpoch: 0, surfaceGeneration: 0)
    cancelled.getOrThrow().update(0.8)
    cancelled.getOrThrow().cancel()
    @Expect(navigator.currentEntry().location.id, "detail3")
}

@Test
func routeRestorationKeyDefaultsToTheRouteName(): Unit {
    @Expect(routeLocation("detail").restorationKey, "detail")
    @Expect(routeLocation("detail", restoration: "session/7").restorationKey, "session/7")
    @Expect(routeLocation("detail") == routeLocation("detail"))
    @Expect(routeLocation("detail") != routeLocation("other"))
    let entry = RouteEntry(routeLocation("home", restoration: "home/v1"))
    @Expect(entry.restorationKey(), "home/v1")
}

@Test
func routeLifecycleRejectsIllegalTransitions(): Unit {
    let scope = RouteScope(routeLocation("home"))
    // Created cannot jump straight to Active.
    @Expect(!scope.enterPhase(RoutePhase.Active))
    @Expect(scope.phase(), RoutePhase.Created)
    @Expect(scope.enterPhase(RoutePhase.Entering))
    @Expect(scope.enterPhase(RoutePhase.Active))
    @Expect(scope.enterPhase(RoutePhase.Suspended))
    @Expect(scope.enterPhase(RoutePhase.Active))
    @Expect(scope.enterPhase(RoutePhase.Disposed))
    @Expect(scope.isReleased())
    @Expect(!scope.enterPhase(RoutePhase.Active))
}
