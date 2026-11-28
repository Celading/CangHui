#!/usr/bin/env bash
set -euo pipefail

# A default release artifact must carry no platform diagnostics collection route.
#
# The contract type itself has to exist in release: a consumer that opts in still constructs a
# receipt, and it must be able to. What must not exist is the collection path — the environment
# reads that turn a running process into host facts. This checks the built binary rather than the
# source, because `@When` annotations are a compiler instruction and only the artifact proves what
# the compiler did with them.

if [[ "$(uname -s)" == "Darwin" && -z "${SDKROOT:-}" ]]; then
  export SDKROOT="$(xcrun --show-sdk-path)"
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CJC_BIN="$(command -v cjc)"
CANGJIE_ROOT="${CANGJIE_HOME:-$(cd "$(dirname "${CJC_BIN}")/.." && pwd)}"
if [[ "$(uname -m)" == "arm64" ]]; then
  CANGJIE_RUNTIME_DIR="${CANGJIE_ROOT}/runtime/lib/darwin_aarch64_cjnative"
else
  CANGJIE_RUNTIME_DIR="${CANGJIE_ROOT}/runtime/lib/darwin_x86_64_cjnative"
fi
# The fixture links the Cangjie runtime and SDL by rpath, so running it needs both on the search
# path. Deriving them here is what the neighbouring gate does; without it the program does not
# start and every grep below reads an empty pipe as a wrong answer.
export DYLD_LIBRARY_PATH="${ROOT_DIR}/sdl/.sdl3:${CANGJIE_RUNTIME_DIR}${DYLD_LIBRARY_PATH:+:${DYLD_LIBRARY_PATH}}"
WORK_ROOT="${1:-$(mktemp -d "${TMPDIR:-/tmp}/canghui-diagnostics-gate.XXXXXX")}"
FIXTURE="${ROOT_DIR}/tools/release-fixtures/platform-diagnostics-gate"
RELEASE_DIR="${WORK_ROOT}/release"
DEBUG_DIR="${WORK_ROOT}/debug"

mkdir -p "${WORK_ROOT}"

echo "==> build the diagnostics fixture in both profiles"
(cd "${FIXTURE}" && cjpm build -j 1 --target-dir "${RELEASE_DIR}")
(cd "${FIXTURE}" && cjpm build -g -j 1 --target-dir "${DEBUG_DIR}")

RELEASE_BIN="${RELEASE_DIR}/release/bin/main"
DEBUG_BIN="${DEBUG_DIR}/debug/bin/main"

for binary in "${RELEASE_BIN}" "${DEBUG_BIN}"; do
  if [[ ! -x "${binary}" ]]; then
    echo "missing executable: ${binary}" >&2
    exit 1
  fi
done

failures=0

echo "==> release binary reports unavailable"
if ! "${RELEASE_BIN}" | grep -q "availability=unavailable"; then
  echo "release receipt did not report unavailable" >&2
  failures=$((failures + 1))
fi

echo "==> debug binary reports available"
if ! "${DEBUG_BIN}" | grep -q "availability=available"; then
  echo "debug receipt did not report available" >&2
  failures=$((failures + 1))
fi

# The collection path reads these variable names. Their presence in a release binary is the
# artifact-level proof that the environment reads survived compilation.
echo "==> release binary carries no environment collection route"
for needle in OS_VERSION PROCESSOR_ARCHITECTURE; do
  if strings "${RELEASE_BIN}" | grep -q "${needle}"; then
    echo "release binary still carries the collection route: ${needle}" >&2
    failures=$((failures + 1))
  fi
done

if [[ "${failures}" -ne 0 ]]; then
  echo "platform diagnostics release exclusion failed (${failures})" >&2
  exit 1
fi

echo "CangHui platform diagnostics release exclusion passed."
