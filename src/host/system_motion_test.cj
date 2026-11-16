package chui.host

@Test
func motionPreferenceNamesAreStable(): Unit {
    @Expect(systemMotionPreferenceName(SystemMotionPreference.Standard), "standard")
    @Expect(systemMotionPreferenceName(SystemMotionPreference.Reduced), "reduced")
    @Expect(systemMotionPreferenceName(SystemMotionPreference.Unspecified), "unspecified")
    @Expect(SystemMotionPreference.Reduced == SystemMotionPreference.Reduced, true)
    @Expect(SystemMotionPreference.Reduced != SystemMotionPreference.Standard, true)
}

@Test
func reducedMotionFollowsSystemUnlessOverridden(): Unit {
    @Expect(resolveReduceMotion(SystemMotionPreference.Reduced), true)
    @Expect(resolveReduceMotion(SystemMotionPreference.Standard), false)
    @Expect(resolveReduceMotion(SystemMotionPreference.Unspecified), false)
    @Expect(resolveReduceMotion(SystemMotionPreference.Reduced, override: false), false)
    @Expect(resolveReduceMotion(SystemMotionPreference.Standard, override: true), true)
    @Expect(resolveReduceMotion(SystemMotionPreference.Unspecified, override: true), true)
}
