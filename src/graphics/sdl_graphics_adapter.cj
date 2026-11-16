package chui.graphics

import sdl.Renderer

/**
 * SDL3-backed graphics adapter: the second independent implementation of
 * `GraphicsAdapter`, so the negotiation contract is proven by more than the fake.
 *
 * The adapter exposes what the live renderer can actually tell us — the SDL
 * backend name — and enforces surface requirements against limits the caller
 * supplies. It never claims a capability the renderer did not prove: compute is
 * opt-in by the caller, and device creation stays provider-owned.
 */
public class SdlGraphicsAdapter <: GraphicsAdapter {
    private let renderer: Renderer
    private let limits: GraphicsLimits
    private let computeEnabled: Bool
    private var selected = false
    private var surfaceId = ""
    private var generation: Int64 = 0

    public init(renderer: Renderer, limits: GraphicsLimits, computeEnabled!: Bool = false) {
        this.renderer = renderer
        this.limits = limits
        this.computeEnabled = computeEnabled
    }

    public func capabilities(): GraphicsAdapterCapabilities {
        let driver = renderer.driverName()
        let capabilities = if (computeEnabled) {
            [
                GraphicsCapability.RenderPipeline,
                GraphicsCapability.SampledTexture,
                GraphicsCapability.DepthTexture,
                GraphicsCapability.ComputePipeline,
                GraphicsCapability.StorageBuffer
            ]
        } else {
            [
                GraphicsCapability.RenderPipeline,
                GraphicsCapability.SampledTexture,
                GraphicsCapability.DepthTexture
            ]
        }
        GraphicsAdapterCapabilities(
            "sdl3",
            if (driver.isEmpty()) { "unknown" } else { driver },
            sdlGraphicsBackend(driver),
            if (computeEnabled) { GraphicsProfile.Compute3D } else { GraphicsProfile.Core3D },
            limits,
            capabilities: capabilities)
    }

    public func select(
        request: GraphicsAdapterRequest,
        surface: GraphicsSurfaceLease
    ): GraphicsAdapterSelection {
        let offered = capabilities()
        if (selected && surface.id != surfaceId) {
            return selection(GraphicsAdapterSelectionStatus.Rejected, "adapter-busy", request, offered, surface,
                "adapter already owns another surface")
        }
        if (selected && surface.generation <= generation) {
            return selection(GraphicsAdapterSelectionStatus.Rejected, "stale-generation", request, offered, surface,
                "surface generation must advance before reselection")
        }
        for (i in 0..request.requiredCapabilityCount()) {
            let required = request.requiredCapabilityAt(i)
            if (!offered.has(required)) {
                return selection(GraphicsAdapterSelectionStatus.Unsupported,
                    "missing-capability:" + graphicsCapabilityName(required), request, offered, surface,
                    "required graphics capability is unavailable")
            }
        }
        match (request.minimumLimits) {
            case Some(required) =>
                if (!limits.supports(required)) {
                    return selection(GraphicsAdapterSelectionStatus.Unsupported, "limits-unsupported",
                        request, offered, surface, "requested graphics limits exceed provider limits")
                }
            case None => ()
        }
        if (surface.pixelWidth > limits.maxTextureDimension2D ||
            surface.pixelHeight > limits.maxTextureDimension2D) {
            return selection(GraphicsAdapterSelectionStatus.Unsupported, "surface-too-large",
                request, offered, surface, "surface pixels exceed the maximum texture dimension")
        }
        let profileSupported = offered.supportsProfile(request.profile)
        if (!profileSupported && !request.allowFallback) {
            return selection(GraphicsAdapterSelectionStatus.Unsupported, "profile-unsupported",
                request, offered, surface, "requested graphics profile is unavailable")
        }
        selected = true
        surfaceId = surface.id
        generation = surface.generation
        if (profileSupported) {
            selection(GraphicsAdapterSelectionStatus.Selected, "selected", request, offered, surface,
                "sdl adapter selected " + renderer.driverName())
        } else {
            selection(GraphicsAdapterSelectionStatus.Degraded, "profile-fallback", request, offered, surface,
                "sdl adapter selected its available profile")
        }
    }

    public func release(releasedSurfaceId: String, releasedGeneration: Int64): GraphicsAdapterReceipt {
        if (!selected) {
            return GraphicsAdapterReceipt(false, "release", "not-selected",
                releasedSurfaceId, releasedGeneration, detail: "adapter has no selected surface")
        }
        if (releasedSurfaceId != surfaceId || releasedGeneration != generation) {
            return GraphicsAdapterReceipt(false, "release", "stale-generation",
                releasedSurfaceId, releasedGeneration, detail: "adapter rejected stale release")
        }
        selected = false
        surfaceId = ""
        generation = 0
        GraphicsAdapterReceipt(true, "release", "released",
            releasedSurfaceId, releasedGeneration, detail: "surface released")
    }

    public func isSelected(): Bool { selected }

    private func selection(
        status: GraphicsAdapterSelectionStatus,
        code: String,
        request: GraphicsAdapterRequest,
        offered: GraphicsAdapterCapabilities,
        surface: GraphicsSurfaceLease,
        detail: String
    ): GraphicsAdapterSelection {
        GraphicsAdapterSelection(status, code, request, offered, surface, detail: detail)
    }
}

/**
 * Maps an SDL render backend name to the portable backend identity.
 *
 * Unknown names stay `Software`: the portable enum has no "other" member, and
 * claiming a GPU backend we cannot prove would be worse than the conservative
 * answer. The original driver name remains visible in `adapterId`.
 */
public func sdlGraphicsBackend(driver: String): GraphicsBackend {
    match (driver) {
        case "metal" => GraphicsBackend.Metal
        case "vulkan" => GraphicsBackend.Vulkan
        case "direct3d11" | "d3d11" => GraphicsBackend.D3D11
        case "direct3d12" | "d3d12" => GraphicsBackend.D3D12
        case "opengl" | "opengles" | "opengles2" | "gles2" => GraphicsBackend.OpenGLES
        case "gpu" | "webgpu" => GraphicsBackend.WebGPU
        case _ => GraphicsBackend.Software
    }
}
