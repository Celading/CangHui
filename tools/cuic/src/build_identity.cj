package cuic

// The installer replaces these values only in its disposable source copy. A direct repository
// build stays explicitly unembedded instead of pretending to identify a particular commit.
let CUIC_BUILD_CHANNEL = "development"
let CUIC_BUILD_REVISION = "unembedded"

/**
 * Oldest compiler that may build a source SDK.
 *
 * The SDK ships `compilerVersion` for provenance. Matching it exactly meant a
 * newer host compiler was refused, so the packaged toolchain could not build
 * an SDK it is fully compatible with. This is the floor; anything at or above
 * it is accepted.
 */
let SOURCE_SDK_COMPILER_FLOOR = "1.1.3"

func renderCuicVersion(): String {
    "cuic ${VERSION} (${CUIC_BUILD_CHANNEL}@${CUIC_BUILD_REVISION})"
}
