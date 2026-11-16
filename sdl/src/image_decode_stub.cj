package sdl

// SDL_image is only wired on macOS in this slice. Other hosts keep building and
// report a classified unsupported failure; they are not silently treated as
// capable, and no fallback decoder is invented here.

@When[os != "macOS"]
internal func imageDecoderDescription(): String {
    "not integrated on this platform yet (macOS is the only proven decoder host)"
}

@When[os != "macOS"]
internal func sdlImageAvailable(): Bool { false }

@When[os != "macOS"]
internal func decodeSdlImageSurface(path: String): CPointer<Unit> {
    throw CuiException("image-decoder-unavailable: SDL_image is not integrated on this platform")
}
