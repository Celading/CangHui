package chui.host

@Test
func iosHostAcceptsTheIphoneAndIpadForegroundCycle(): Unit {
    let provider = IOSMobileApplicationHostProvider("com.example.canghui")
    @Expect(provider.applyLifecycle(AppLifecycleState.Inactive, 1), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Background, 2), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Inactive, 3), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Active, 4), true)
    @Expect(provider.lifecycleState(), AppLifecycleState.Active)
    @Expect(provider.lifecycleEpoch(), 4)
}

@Test
func iosHostRejectsALegalLookingEdgeFromSuspended(): Unit {
    let provider = IOSMobileApplicationHostProvider("com.example.canghui")
    @Expect(provider.applyLifecycle(AppLifecycleState.Background, 1), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Suspended, 2), true)
    // iOS never resumes straight into Inactive; only Background or Active are produced.
    @Expect(provider.applyLifecycle(AppLifecycleState.Inactive, 3), false)
    @Expect(provider.lifecycleState(), AppLifecycleState.Suspended)
    @Expect(provider.lifecycleEpoch(), 2)
    @Expect(provider.applyLifecycle(AppLifecycleState.Background, 3), true)
}

@Test
func iosHostTreatsTerminatingAsTerminal(): Unit {
    let provider = IOSMobileApplicationHostProvider("com.example.canghui")
    @Expect(provider.applyLifecycle(AppLifecycleState.Active, 1), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Terminating, 2), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Active, 3), false)
    @Expect(provider.applyLifecycle(AppLifecycleState.Background, 4), false)
    @Expect(provider.lifecycleState(), AppLifecycleState.Terminating)
    @Expect(provider.lifecycleEpoch(), 2)
}

@Test
func iosHostKeepsEpochMonotonicAndStateIdempotent(): Unit {
    let provider = IOSMobileApplicationHostProvider("com.example.canghui")
    @Expect(provider.applyLifecycle(AppLifecycleState.Active, 2), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Active, 2), true)
    @Expect(provider.applyLifecycle(AppLifecycleState.Inactive, 1), false)
    @Expect(provider.applyLifecycle(AppLifecycleState.Inactive, 2), false)
    @Expect(provider.lifecycleState(), AppLifecycleState.Active)
}
