#!/usr/bin/env bash
# Prepare the pinned macOS SDL runtime in sdl/.sdl3.
#
# The copies are retargeted to their in-repository path: a plain copy keeps the
# upstream install name (/opt/homebrew/opt/sdl3/...), so every binary would load
# the host's current Homebrew build instead of the pinned file. Packaging rewrites
# the id again (see scripts/build-source-sdk.py); this script only makes local
# builds and tests run against the pinned copies.
#
# Usage: bash scripts/bootstrap-macos.sh [--force]
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FFI_DIR="${PROJECT_ROOT}/sdl/.sdl3"
RECORD="${PROJECT_ROOT}/sdl/UPSTREAM.md"
FORCE=0
[[ "${1:-}" == "--force" ]] && FORCE=1

if ! command -v brew >/dev/null 2>&1; then
    printf 'Homebrew is required to locate SDL3 and SDL3_ttf.\n' >&2
    exit 1
fi

recorded_field() {
    python3 - "$RECORD" "$1" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(rf"{sys.argv[2]}:\s*`([^`]+)`", text)
print(match.group(1) if match else "")
PY
}

release_marker() {
    python3 - "$1" <<'PY'
import pathlib, re, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
match = re.search(rb"SDL-release-(\d+\.\d+\.\d+)-\d+-g([0-9a-f]+)", data)
print(f"{match.group(1).decode()} @ {match.group(2).decode()}" if match else "")
PY
}

RECORDED_VERSION="$(recorded_field "参考发布线")"
RECORDED_REVISION="$(recorded_field "参考 revision")"
RECORDED_REVISION_SHORT="${RECORDED_REVISION:0:9}"
EXPECTED_MARKER="${RECORDED_VERSION} @ ${RECORDED_REVISION_SHORT}"

pin_library() {
    local source="$1"
    local name="$2"
    local target="${FFI_DIR}/${name}"
    if [[ -f "${target}" ]]; then
        local existing
        existing="$(release_marker "${target}")"
        if [[ -z "${existing}" ]]; then
            # SDL3_ttf carries no release marker; keep the supplied build as-is.
            install_name_tool -id "${target}" "${target}"
            printf 'Kept %s (no release marker; version recorded by hash)\n' "${name}"
            return
        fi
        if [[ -n "${EXPECTED_MARKER}" && "${existing}" == "${EXPECTED_MARKER}" ]]; then
            # Keep the already-pinned build; re-running must not silently upgrade it.
            install_name_tool -id "${target}" "${target}"
            printf 'Kept pinned %s (%s)\n' "${name}" "${existing}"
            return
        fi
        if [[ "${FORCE}" -eq 0 ]]; then
            printf 'Refusing to replace %s: recorded "%s", present "%s".\n' \
                "${name}" "${EXPECTED_MARKER}" "${existing:-no release marker}" >&2
            printf 'Pass --force to pin the host build instead, then update sdl/UPSTREAM.md.\n' >&2
            exit 1
        fi
    fi
    # Resolve symlinks first: retargeting a symlink would edit the Homebrew file.
    cp -f "$(readlink -f "${source}")" "${target}"
    install_name_tool -id "${target}" "${target}"
    printf 'Pinned %s (%s)\n' "${name}" "$(release_marker "${target}")"
}

pin_library "$(brew --prefix sdl3)/lib/libSDL3.dylib" "libSDL3.dylib"
pin_library "$(brew --prefix sdl3_ttf)/lib/libSDL3_ttf.dylib" "libSDL3_ttf.dylib"
# SDL3_ttf may resolve SDL3 through Homebrew's opt path or an @rpath name; point
# it at the sibling pinned copy so a process never loads two SDL3 instances.
for dependency in $(otool -L "${FFI_DIR}/libSDL3_ttf.dylib" | awk '/libSDL3\.0?\.dylib/ {print $1}'); do
    install_name_tool -change "${dependency}" "@loader_path/libSDL3.dylib" \
        "${FFI_DIR}/libSDL3_ttf.dylib"
done

# install_name_tool invalidates the code signature, and arm64 refuses to load an
# invalidly signed dylib. Re-sign ad hoc; distribution signing stays a packaging step.
for library in "${FFI_DIR}/libSDL3.dylib" "${FFI_DIR}/libSDL3_ttf.dylib"; do
    codesign --force --sign - "${library}" 2>/dev/null
done

printf 'Prepared %s\n' "${FFI_DIR}"
python3 "${PROJECT_ROOT}/scripts/verify-sdl-provenance.py" --local
