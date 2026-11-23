package cuic

/*
 * Acceptance-ladder counterexamples.
 *
 * The load-bearing case is `aFalseGreenPacketIsRejected`: a packet with a green unit test, an
 * unwired production entry, and a claim of completion. That exact shape produced three defects on
 * 2026-11-23 (a recursive decoder, a gate the render path never consulted, a digest missing a field
 * its comment claimed), and each one looked finished from the outside.
 */

@Test
func rungsParseInTheOrderAPacketClimbsThem(): Unit {
    @Expect(AcceptanceRung.parse("issue-readback").getOrThrow().label(), "issue-readback")
    @Expect(AcceptanceRung.parse("consumer-replay").getOrThrow().label(), "consumer-replay")
    @Expect(AcceptanceRung.parse("broker-settlement").getOrThrow().label(), "broker-settlement")
    @Expect(AcceptanceRung.parse("done").isNone())
    @Expect(AcceptanceRung.parse("").isNone())
}

@Test
func aFalseGreenPacketIsRejected(): Unit {
    // Everything a reviewer reads looks green: tests are claimed and clearly passed. The production
    // entry is not wired, and that single fact has to make the packet incomplete.
    let packet = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.IssueReadback, AcceptanceRung.TargetedAndFullTests],
        evidenced: [AcceptanceRung.IssueReadback, AcceptanceRung.TargetedAndFullTests],
        productionEntryWired: false,
        platformEvidence: false)
    let defects = acceptanceDefects(packet)
    @Expect(defects.size >= 1)
    var named = false
    for (defect in defects) {
        if (defect.contains("production entry is not wired")) {
            named = true
        }
    }
    @Expect(named)
    @Expect(acceptanceLine(packet).contains("verdict=incomplete"))
}

@Test
func aClaimWithoutEvidenceIsRejected(): Unit {
    // "I ran the release gate" is not the same as a receipt that says so.
    let packet = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.IssueReadback, AcceptanceRung.PublicSurfaceAndReleaseGates],
        evidenced: [AcceptanceRung.IssueReadback],
        productionEntryWired: true,
        platformEvidence: false)
    let defects = acceptanceDefects(packet)
    @Expect(defects.size, 1)
    @Expect(defects[0].contains("public-surface-and-release-gates"))
}

@Test
func platformBehaviourWithoutADeviceReceiptStaysUnverified(): Unit {
    // A platform row that was never run on a device cannot be written as delivered.
    let packet = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.IssueReadback, AcceptanceRung.TargetedAndFullTests],
        evidenced: [AcceptanceRung.IssueReadback, AcceptanceRung.TargetedAndFullTests],
        productionEntryWired: true,
        platformEvidence: true)
    let defects = acceptanceDefects(packet)
    @Expect(defects.size, 1)
    @Expect(defects[0].contains("without a device receipt"))
}

@Test
func settlementBeforeTheReceiptIsRejected(): Unit {
    let packet = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.ReceiverReceipt, AcceptanceRung.BrokerSettlement],
        evidenced: [AcceptanceRung.ReceiverReceipt, AcceptanceRung.BrokerSettlement],
        productionEntryWired: true,
        platformEvidence: false)
    @Expect(acceptanceDefects(packet).isEmpty())
    let premature = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.BrokerSettlement],
        evidenced: [AcceptanceRung.BrokerSettlement],
        productionEntryWired: true,
        platformEvidence: false)
    let defects = acceptanceDefects(premature)
    @Expect(defects.size, 1)
    @Expect(defects[0].contains("before the receiver receipt"))
}

@Test
func aPacketThatClimbedEveryRungIsComplete(): Unit {
    let all = ACCEPTANCE_RUNG_ALL
    let packet = PacketRecord(code: "PKT-EXAMPLE-001", claimed: all, evidenced: all,
        productionEntryWired: true, platformEvidence: true)
    @Expect(acceptanceDefects(packet).isEmpty())
    let line = acceptanceLine(packet)
    @Expect(line.contains("verdict=complete"))
    @Expect(!line.contains("defects="))
}

@Test
func theLineIsStableAndNamesTheCounts(): Unit {
    let packet = PacketRecord(
        code: "PKT-EXAMPLE-001",
        claimed: [AcceptanceRung.IssueReadback],
        evidenced: [AcceptanceRung.IssueReadback],
        productionEntryWired: true,
        platformEvidence: false)
    let first = acceptanceLine(packet)
    let second = acceptanceLine(packet)
    @Expect(first, second)
    @Expect(first.contains("protocol=canghui.acceptance.v1"))
    @Expect(first.contains("code=PKT-EXAMPLE-001"))
    @Expect(first.contains("production-entry-wired=yes"))
}

@Test
func theParserRejectsAnUnknownKeyAndAnUnknownRung(): Unit {
    // A typo that silently produces an empty field is worse than a parse failure: the record then
    // claims a rung it never listed.
    let unknownKey = try {
        parsePacketRecord("code=X\nclaimed-by=issue-readback\n")
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(unknownKey)
    let unknownRung = try {
        parsePacketRecord("code=X\nclaimed=issue-readback,made-up\n")
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(unknownRung)
    let noCode = try {
        parsePacketRecord("claimed=issue-readback\n")
        false
    } catch (_: CuicError) {
        true
    }
    @Expect(noCode)
}

@Test
func theParserReadsAWellFormedRecord(): Unit {
    let text = "code=PKT-EXAMPLE-001\n" +
        "claimed=issue-readback,red-counterexample,targeted-and-full-tests\n" +
        "evidenced=issue-readback,targeted-and-full-tests\n" +
        "production-entry-wired=yes\n"
    let record = parsePacketRecord(text)
    @Expect(record.code, "PKT-EXAMPLE-001")
    @Expect(record.claimed.size, 3)
    @Expect(record.evidenced.size, 2)
    @Expect(record.productionEntryWired)
    @Expect(acceptanceDefects(record).size, 1)
}
