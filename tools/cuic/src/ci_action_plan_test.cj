package cuic

/*
 * A1–A3 acceptance: an action cannot carry shell text, a plan executes nothing, and a skipped
 * action says why.
 */

private let SAMPLE_MANIFEST = """
[ci]
schema = "canghui.ci/v1"
defaultTarget = "macos"

[[ci.action]]
name = "verify-ui"
command = "probe"
targets = ["macos", "ios", "android", "harmony"]
mode = "debug"
inputs = ["probe-id", "script"]
outputs = ["semantic-snapshot", "draw-ir", "receipt"]

[[ci.action]]
name = "release-guard"
command = "release-exclusion"
targets = ["macos", "ios", "android", "harmony"]
mode = "release"
outputs = ["receipt"]

[[ci.action]]
name = "apple-only"
command = "package"
targets = ["macos", "ios"]
mode = "release"
outputs = ["artifact-manifest"]
"""

@Test
func manifestParsesEveryDeclaredAction(): Unit {
    let actions = parseCiActions(SAMPLE_MANIFEST)
    @Expect(actions.size, 3)
    @Expect(actions[0].name, "verify-ui")
    @Expect(actions[0].command.label(), "probe")
    @Expect(actions[0].targets.size, 4)
    @Expect(actions[0].mode.label(), "debug")
    @Expect(actions[0].inputs.size, 2)
    @Expect(actions[0].outputs.size, 3)
    @Expect(actions[1].command.label(), "release-exclusion")
    @Expect(actions[1].mode.label(), "release")
}

@Test
func unknownCommandIsRejected(): Unit {
    // The allowlist is the whole point: a free-form command name would be a shell-text hole.
    let manifest = """
[[ci.action]]
name = "sneaky"
command = "curl"
targets = ["macos"]
"""
    var rejected = false
    var message = ""
    try {
        let _ = parseCiActions(manifest)
    } catch (error: CiManifestError) {
        rejected = true
        message = error.message
    }
    @Expect(rejected)
    @Expect(message.contains("unknown command"))
}

@Test
func duplicateActionNameIsRejected(): Unit {
    let manifest = """
[[ci.action]]
name = "dup"
command = "build"
targets = ["macos"]

[[ci.action]]
name = "dup"
command = "unit"
targets = ["macos"]
"""
    var rejected = false
    var message = ""
    try {
        let _ = parseCiActions(manifest)
    } catch (error: CiManifestError) {
        rejected = true
        message = error.message
    }
    @Expect(rejected)
    @Expect(message.contains("duplicate"))
}

@Test
func unknownKeyIsRejected(): Unit {
    // A typo must fail loudly rather than produce an action with a silently empty field.
    let manifest = """
[[ci.action]]
name = "x"
command = "build"
targets = ["macos"]
shell = "rm -rf /"
"""
    var rejected = false
    try {
        let _ = parseCiActions(manifest)
    } catch (_: CiManifestError) {
        rejected = true
    }
    @Expect(rejected)
}

@Test
func actionWithoutCommandIsRejected(): Unit {
    let manifest = """
[[ci.action]]
name = "x"
targets = ["macos"]
"""
    var rejected = false
    try {
        let _ = parseCiActions(manifest)
    } catch (_: CiManifestError) {
        rejected = true
    }
    @Expect(rejected)
}

@Test
func planIncludesMatchingAndSkipsTheRest(): Unit {
    let actions = parseCiActions(SAMPLE_MANIFEST)
    let steps = planCiActions(actions, "harmony")
    @Expect(steps.size, 3)
    // verify-ui and release-guard target harmony; apple-only does not.
    @Expect(steps[0].included, true)
    @Expect(steps[1].included, true)
    @Expect(steps[2].included, false)
    @Expect(steps[2].reason.contains("harmony"))
}

@Test
func skippedActionsAreListedNotDropped(): Unit {
    // A plan that silently omits a capability teaches the caller it does not exist.
    let actions = parseCiActions(SAMPLE_MANIFEST)
    let steps = planCiActions(actions, "windows")
    @Expect(steps.size, 3)
    var skipped = 0
    for (step in steps) {
        if (!step.included) { skipped += 1 }
    }
    @Expect(skipped, 3)
}

@Test
func planIsDryRunAndStable(): Unit {
    let actions = parseCiActions(SAMPLE_MANIFEST)
    let steps = planCiActions(actions, "macos")
    let first = describeCiPlan(steps, "macos")
    let second = describeCiPlan(steps, "macos")
    @Expect(first, second)
    @Expect(first.contains("\"dry_run\":true"))
    @Expect(first.contains("canghui.ci.plan.v1"))
    @Expect(first.contains("\"target\":\"macos\""))
    // The command appears as the allowlisted name, never as shell text.
    @Expect(first.contains("\"command\":\"probe\""))
    @Expect(!first.contains("rm -rf"))
}

@Test
func planPreservesManifestOrder(): Unit {
    let actions = parseCiActions(SAMPLE_MANIFEST)
    let steps = planCiActions(actions, "macos")
    @Expect(steps[0].action.name, "verify-ui")
    @Expect(steps[1].action.name, "release-guard")
    @Expect(steps[2].action.name, "apple-only")
}

@Test
func emptyManifestProducesAnEmptyPlan(): Unit {
    let actions = parseCiActions("[ci]\nschema = \"canghui.ci/v1\"\n")
    @Expect(actions.size, 0)
    let text = describeCiPlan(planCiActions(actions, "macos"), "macos")
    @Expect(text.contains("\"steps\":[]"))
}

@Test
func commentsAndBlankLinesAreIgnored(): Unit {
    let manifest = """
# leading comment
[[ci.action]]

# an action follows
name = "a"
command = "build"
targets = ["macos"]
"""
    let actions = parseCiActions(manifest)
    @Expect(actions.size, 1)
    @Expect(actions[0].name, "a")
}

@Test
func everyAllowlistedCommandHasAStableLabel(): Unit {
    let names = ["build", "unit", "probe", "event", "perf", "release-exclusion", "package"]
    for (name in names) {
        let parsed = CiActionCommand.parse(name)
        @Expect(parsed.isSome())
        @Expect(parsed.getOrThrow().label(), name)
    }
    // An arbitrary command is not in the vocabulary.
    @Expect(CiActionCommand.parse("sh").isNone())
    @Expect(CiActionCommand.parse("bash").isNone())
}

@Test
func actionDescribeIsStableJson(): Unit {
    let actions = parseCiActions(SAMPLE_MANIFEST)
    let first = actions[0].describe()
    @Expect(first.contains("\"name\":\"verify-ui\""))
    @Expect(first.contains("\"command\":\"probe\""))
    @Expect(first.contains("\"mode\":\"debug\""))
    @Expect(first.startsWith("{"))
    @Expect(first.endsWith("}"))
}
