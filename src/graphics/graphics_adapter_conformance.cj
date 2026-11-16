package chui.graphics

import std.collection.ArrayList

/**
 * One conformance assertion against a provider-neutral graphics adapter.
 *
 * Detail is free text for humans; `ok` is the only machine truth.
 */
public struct GraphicsAdapterCheck {
    public let name: String
    public let ok: Bool
    public let detail: String

    public init(name: String, ok: Bool, detail!: String = "") {
        this.name = name
        this.ok = ok
        this.detail = detail
    }
}

/** Result of running the shared adapter conformance probe. */
public class GraphicsAdapterConformanceReport {
    public let providerId: String
    public let adapterId: String
    private let checks = ArrayList<GraphicsAdapterCheck>()

    public init(providerId: String, adapterId: String) {
        this.providerId = providerId
        this.adapterId = adapterId
    }

    public func add(name: String, ok: Bool, detail!: String = ""): Unit {
        checks.add(GraphicsAdapterCheck(name, ok, detail: detail))
    }

    public func checkCount(): Int64 { checks.size }
    public func checkAt(index: Int64): GraphicsAdapterCheck { checks[index] }

    public func failureCount(): Int64 {
        var failures: Int64 = 0
        for (check in checks) {
            if (!check.ok) { failures = failures + 1 }
        }
        failures
    }

    /** An adapter passes only when at least one check ran and every check passed. */
    public func passed(): Bool { checks.size > 0 && failureCount() == 0 }

    public func toJson(): String {
        var out = "{\"protocol\":\"canghui.graphics-adapter-conformance.v0\""
        out += ",\"providerId\":\"${conformanceEscape(providerId)}\""
        out += ",\"adapterId\":\"${conformanceEscape(adapterId)}\""
        out += ",\"passed\":${passed()}"
        out += ",\"failures\":${failureCount()}"
        out += ",\"checks\":["
        var first = true
        for (check in checks) {
            if (!first) { out += "," }
            first = false
            out += "{\"name\":\"${conformanceEscape(check.name)}\""
            out += ",\"ok\":${check.ok}"
            out += ",\"detail\":\"${conformanceEscape(check.detail)}\"}"
        }
        out + "]}"
    }
}

/**
 * Runs the adapter invariants every backend must satisfy before it is accepted.
 *
 * The probe never allocates a device: it only exercises the negotiation
 * contract, so a headless backend and a device backend answer the same
 * questions. Order matters — the first check runs while the adapter is pristine,
 * so an adapter may not rely on a prior successful selection.
 */
public func runGraphicsAdapterConformance(
    adapter: GraphicsAdapter,
    lease: GraphicsSurfaceLease
): GraphicsAdapterConformanceReport {
    var providerId = ""
    var adapterId = ""
    var capabilities: ?GraphicsAdapterCapabilities = None
    try {
        let offered = adapter.capabilities()
        providerId = offered.providerId
        adapterId = offered.adapterId
        capabilities = offered
    } catch (error: Exception) {
        providerId = "<unavailable>"
        adapterId = "<unavailable>"
    }
    let report = GraphicsAdapterConformanceReport(providerId, adapterId)

    match (capabilities) {
        case Some(offered) =>
            report.add("capabilities-identity", !offered.providerId.isEmpty() && !offered.adapterId.isEmpty(),
                detail: offered.providerId + "/" + offered.adapterId + " " + graphicsBackendName(offered.backend))
            report.add("capabilities-profile",
                offered.has(GraphicsCapability.RenderPipeline) &&
                offered.has(GraphicsCapability.SampledTexture) &&
                offered.has(GraphicsCapability.DepthTexture),
                detail: graphicsProfileName(offered.profile))
            var stable = false
            try {
                let again = adapter.capabilities()
                stable = again.providerId == offered.providerId &&
                    again.adapterId == offered.adapterId &&
                    again.backend == offered.backend &&
                    again.profile == offered.profile
            } catch (error: Exception) {
                stable = false
            }
            report.add("capabilities-stable", stable, detail: "two calls report the same snapshot")
        case None =>
            report.add("capabilities-identity", false, detail: "capabilities() threw")
    }

    let offeredCapabilities = match (capabilities) {
        case Some(value) => value
        case None => return report
    }

    // Pristine adapter: releasing a surface it never selected must be refused, not fatal.
    var earlyRelease = false
    try {
        earlyRelease = !adapter.release(lease.id, lease.generation).ok
    } catch (error: Exception) {
        earlyRelease = false
    }
    report.add("release-before-select", earlyRelease, detail: "release must not report success before select")

    // A requirement the adapter does not offer must be refused before any selection.
    let missing = firstAbsentCapability(offeredCapabilities)
    match (missing) {
        case Some(capability) =>
            var unsupported = false
            var code = ""
            try {
                let request = GraphicsAdapterRequest(GraphicsProfile.Core3D,
                    requiredCapabilities: [capability])
                let selection = adapter.select(request, lease)
                unsupported = selection.status == GraphicsAdapterSelectionStatus.Unsupported
                code = selection.code
            } catch (error: Exception) {
                unsupported = false
                code = "threw"
            }
            report.add("unsupported-requirement", unsupported,
                detail: graphicsCapabilityName(capability) + " -> " + code)
        case None =>
            report.add("unsupported-requirement", true, detail: "not-applicable: adapter offers every capability")
    }

    let baseRequest = GraphicsAdapterRequest(GraphicsProfile.Core3D)
    var selectedOnBase = false
    try {
        let selection = adapter.select(baseRequest, lease)
        selectedOnBase = selection.ok() &&
            selection.surfaceId == lease.id &&
            selection.generation == lease.generation
        if (!selectedOnBase) {
            report.add("select-core3d", false,
                detail: graphicsAdapterSelectionStatusName(selection.status) + ":" + selection.code)
            return report
        }
    } catch (error: Exception) {
        report.add("select-core3d", false, detail: "select threw: " + error.message)
        return report
    }
    report.add("select-core3d", true, detail: "surface " + lease.id + " generation " + lease.generation.toString())

    // Re-selecting while a surface is held may be refused or repeated, but it must
    // never hand the caller a different surface.
    var heldSurfaceStable = false
    try {
        let selection = adapter.select(baseRequest, lease)
        heldSurfaceStable = !selection.ok() || selection.surfaceId == lease.id
    } catch (error: Exception) {
        heldSurfaceStable = true
    }
    report.add("select-while-held", heldSurfaceStable, detail: "a held surface is never silently replaced")

    var released = false
    try {
        released = adapter.release(lease.id, lease.generation).ok
    } catch (error: Exception) {
        released = false
    }
    report.add("release-selected", released, detail: "release of the selected pair succeeds")

    var secondReleaseRefused = false
    try {
        secondReleaseRefused = !adapter.release(lease.id, lease.generation).ok
    } catch (error: Exception) {
        secondReleaseRefused = false
    }
    report.add("release-twice", secondReleaseRefused, detail: "a second release of the same pair is refused")

    // After release the adapter must accept a new generation for the same surface.
    let nextLease = GraphicsSurfaceLease(
        lease.id,
        lease.platformToken,
        lease.logicalWidth,
        lease.logicalHeight,
        lease.pixelWidth,
        lease.pixelHeight,
        lease.scale,
        lease.generation + 1,
        colorSpace: lease.colorSpace,
        alphaMode: lease.alphaMode)
    var reselected = false
    try {
        let selection = adapter.select(baseRequest, nextLease)
        reselected = selection.ok() && selection.surfaceId == nextLease.id &&
            selection.generation == nextLease.generation
    } catch (error: Exception) {
        reselected = false
    }
    report.add("reselect-after-release", reselected, detail: "generation " + nextLease.generation.toString())
    report
}

private func firstAbsentCapability(capabilities: GraphicsAdapterCapabilities): ?GraphicsCapability {
    let candidates = [
        GraphicsCapability.HdrSurface,
        GraphicsCapability.TimestampQuery,
        GraphicsCapability.Instancing,
        GraphicsCapability.ComputePipeline,
        GraphicsCapability.StorageBuffer
    ]
    for (candidate in candidates) {
        if (!capabilities.has(candidate)) { return candidate }
    }
    None
}

private func conformanceEscape(value: String): String {
    var out = ""
    for (rune in value.toRuneArray()) {
        let code = UInt32(rune)
        if (code == 34) {
            out += "\\\""
        } else if (code == 92) {
            out += "\\\\"
        } else if (code < 32) {
            out += " "
        } else {
            out += rune.toString()
        }
    }
    out
}
