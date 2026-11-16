package chui.host

@Test
func lifecycleTransitionsAllowBackgroundingAndForegrounding(): Unit {
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Launching, AppLifecycleState.Active), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Active, AppLifecycleState.Inactive), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Inactive, AppLifecycleState.Background), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Background, AppLifecycleState.Suspended), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Suspended, AppLifecycleState.Background), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Background, AppLifecycleState.Active), true)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Active, AppLifecycleState.Terminating), true)
}

@Test
func lifecycleTransitionsRejectSkippedAndResurrectedStates(): Unit {
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Launching, AppLifecycleState.Suspended), false)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Active, AppLifecycleState.Launching), false)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Terminating, AppLifecycleState.Active), false)
    @Expect(appLifecycleTransitionAllowed(AppLifecycleState.Terminating, AppLifecycleState.Background), false)
    var rejected = false
    try {
        validateAppLifecycleTransition(AppLifecycleState.Terminating, AppLifecycleState.Active)
    } catch (error: IllegalArgumentException) {
        rejected = error.message.contains("terminating -> active")
    }
    @Expect(rejected, true)
}

@Test
func lifecycleRepeatedStateIsIdempotent(): Unit {
    for (state in [AppLifecycleState.Active, AppLifecycleState.Background, AppLifecycleState.Suspended]) {
        @Expect(appLifecycleTransitionAllowed(state, state), true)
    }
}
