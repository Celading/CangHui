package sdl

import std.collection.ArrayList
import std.env.getVariable

/**
 * SDL_image is an optional provider library, not a link-time dependency: the
 * package still builds on hosts without it and reports a classified
 * `image-decoder-unavailable` failure instead of a missing-symbol crash.
 */
@When[os == "macOS"]
foreign {
    func dlopen(path: CString, flags: Int32): CPointer<Unit>
    func dlsym(handle: CPointer<Unit>, name: CString): CPointer<Unit>
    func dlclose(handle: CPointer<Unit>): Int32
}

@When[os == "macOS"]
internal class SdlImageLoader {
    private var handle = CPointer<Unit>()
    private var load = Option<CFunc<(CString) -> CPointer<Unit>>>.None
    private var detail = ""
    private var resolved = false

    func resolve(): Unit {
        if (resolved) { return }
        resolved = true
        var candidates = ArrayList<String>()
        if (let Some(configured) <- getVariable("CANGHUI_SDL3_IMAGE")) {
            if (!configured.isEmpty()) { candidates.add(configured) }
        }
        candidates.add("libSDL3_image.dylib")
        candidates.add("libSDL3_image.0.dylib")
        candidates.add("/opt/homebrew/lib/libSDL3_image.dylib")
        candidates.add("/usr/local/lib/libSDL3_image.dylib")
        for (name in candidates) {
            var opened = CPointer<Unit>()
            unsafe {
                try (c = LibC.mallocCString(name).asResource()) { opened = dlopen(c.value, 2) }
            }
            if (opened.isNull()) { continue }
            var symbol = CPointer<Unit>()
            unsafe {
                try (c = LibC.mallocCString("IMG_Load").asResource()) { symbol = dlsym(opened, c.value) }
            }
            if (symbol.isNull()) {
                let _ = unsafe { dlclose(opened) }
                continue
            }
            handle = opened
            load = Option<CFunc<(CString) -> CPointer<Unit>>>.Some(CFunc<(CString) -> CPointer<Unit>>(symbol))
            detail = "available (${name})"
            return
        }
        detail = "libSDL3_image not found; set CANGHUI_SDL3_IMAGE or install SDL3_image"
    }

    func description(): String {
        resolve()
        detail
    }

    func available(): Bool {
        resolve()
        load.isSome()
    }

    func loadSurface(path: String): CPointer<Unit> {
        resolve()
        let decoder = match (load) {
            case Some(value) => value
            case None => throw CuiException("image-decoder-unavailable: ${detail}")
        }
        var surface = CPointer<Unit>()
        unsafe {
            try (c = LibC.mallocCString(path).asResource()) { surface = decoder(c.value) }
        }
        if (surface.isNull()) {
            throw CuiException("image-decode-failed: SDL_image could not decode '${path}'")
        }
        surface
    }
}

@When[os == "macOS"]
private var sdlImageLoader = Option<SdlImageLoader>.None

@When[os == "macOS"]
private func activeSdlImageLoader(): SdlImageLoader {
    match (sdlImageLoader) {
        case Some(loader) => loader
        case None =>
            let loader = SdlImageLoader()
            sdlImageLoader = Option<SdlImageLoader>.Some(loader)
            loader
    }
}

@When[os == "macOS"]
internal func imageDecoderDescription(): String { activeSdlImageLoader().description() }

@When[os == "macOS"]
internal func sdlImageAvailable(): Bool { activeSdlImageLoader().available() }

@When[os == "macOS"]
internal func decodeSdlImageSurface(path: String): CPointer<Unit> {
    activeSdlImageLoader().loadSurface(path)
}
