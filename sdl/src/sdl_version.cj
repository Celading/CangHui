package sdl

/**
 * Version of the SDL3 library this process actually loaded, as `major.minor.patch`.
 *
 * With the pinned macOS supply this reports the in-repository build, not the
 * host's Homebrew version; use it to prove which copy a process is running.
 */
public func sdlRuntimeVersion(): String {
    let value = unsafe { SDL_GetVersion() }
    "${value / 1000000}.${(value / 1000) % 1000}.${value % 1000}"
}

/** Upstream revision string of the loaded SDL3 build, e.g. `SDL-release-3.4.12-0-gf87239e71`. */
public func sdlRuntimeRevision(): String {
    unsafe { SDL_GetRevision().toString() }
}
