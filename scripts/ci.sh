#!/usr/bin/env bash
# CangHui local CI: prepare SDL and run package, CLI, security and public-surface gates.
# Usage: bash scripts/ci.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

# The Cangjie driver links with `-syslibroot /` unless SDKROOT names the macOS SDK, which
# fails the link step on a plain shell (_newlocale, _strtod, ___fpclassify* missing). Set it
# here so the lane is reproducible without depending on the caller's environment.
if [[ "$(uname -s)" == "Darwin" && -z "${SDKROOT:-}" ]]; then
  export SDKROOT="$(xcrun --show-sdk-path)"
  echo "==> SDKROOT from xcrun: ${SDKROOT}"
fi

# Every step is recorded with its exit code and duration, and the run ends with a machine
# readable receipt (scripts/ci-receipt.py) instead of a green log line nobody can replay.
# `set -e` means a failing command aborts the run; the trap still records which step it was.
CI_STEP_LOG="${CANGHUI_CI_STEP_LOG:-$(mktemp -t canghui-ci-steps)}"
mkdir -p target
# A receipt from an earlier run must never be readable as this run's evidence.
rm -f target/ci-receipt.json
CI_COMPLETED=0
CI_TEST_ROOT_LOG="${CANGHUI_CI_TEST_ROOT_LOG:-target/ci-tests-root.log}"
CI_TEST_SDL_LOG="${CANGHUI_CI_TEST_SDL_LOG:-target/ci-tests-sdl.log}"
CI_TEST_CUIC_LOG="${CANGHUI_CI_TEST_CUIC_LOG:-target/ci-tests-cuic.log}"
CI_TEST_GUARDKIT_LOG="${CANGHUI_CI_TEST_GUARDKIT_LOG:-target/ci-tests-guardkit.log}"
STEP_NAME=""
STEP_START=0

step() {
  local now
  now="$(date +%s)"
  if [[ -n "${STEP_NAME}" ]]; then
    printf '%s\t0\t%s\n' "${STEP_NAME}" "$(( now - STEP_START ))" >> "${CI_STEP_LOG}"
  fi
  STEP_NAME="$1"
  STEP_START="${now}"
  echo "==> $1"
}

finish_ci() {
  local rc=$? now
  now="$(date +%s)"
  if [[ -n "${STEP_NAME}" ]]; then
    printf '%s\t%s\t%s\n' "${STEP_NAME}" "${rc}" "$(( now - STEP_START ))" >> "${CI_STEP_LOG}"
  fi
  if [[ ${rc} -eq 0 && ${CI_COMPLETED} -eq 1 ]]; then
    python3 scripts/ci-receipt.py \
      --steps "${CI_STEP_LOG}" \
      --test-log "root=${CI_TEST_ROOT_LOG}" \
      --test-log "sdl=${CI_TEST_SDL_LOG}" \
      --test-log "cuic=${CI_TEST_CUIC_LOG}" \
      --test-log "guardkit=${CI_TEST_GUARDKIT_LOG}" \
      --note "local lane: bash scripts/ci.sh" \
      || echo "==> ci-receipt: receipt could not be written (CI result stands)"
  else
    echo "==> CangHui CI failed at step: ${STEP_NAME} (exit ${rc}); no pass receipt written"
  fi
  exit "${rc}"
}
trap finish_ci EXIT

step "CangHui CI on $(uname -s) ($(uname -m))"

# 1. Prepare the pinned macOS SDL runtime in sdl/.sdl3.
# bootstrap-macos.sh retargets the copies to this repository and re-signs them;
# a bare copy keeps the upstream install name and silently runs the host build.
if [[ -f sdl/.sdl3/libSDL3.dylib && -f sdl/.sdl3/libSDL3_ttf.dylib ]]; then
  step "sdl/.sdl3 dylibs present"
else
  step "preparing pinned SDL dylibs"
  bash scripts/bootstrap-macos.sh
fi
step "verifying the pinned runtime identity"
python3 scripts/verify-sdl-provenance.py --local

# Keep ImageIO/CoreText on the system's image codecs. A broad Homebrew search
# path can replace identically named private OS libraries (including libpng).
# This CI owns only its child environment; never alter the caller's shell/profile.
if [[ -n "${DYLD_LIBRARY_PATH:-}" && "${DYLD_LIBRARY_PATH}" != "${ROOT_DIR}/sdl/.sdl3" ]]; then
  step "scoping the CI dynamic-library search path to prepared SDL libraries"
fi
export DYLD_LIBRARY_PATH="${ROOT_DIR}/sdl/.sdl3"

step "CI loader environment regression"
python3 scripts/test-ci-loader-env.py

step "native dependency closure"
python3 scripts/verify-sdl-provenance.py

# 2. Root framework build and tests.
step "root cjpm build + test"
# One job at a time: cjc deadlocks in DumpDepPackage when cjpm runs several dependency
# scanners at once (observed repeatedly on this host; see scripts/test-cli.sh).
cjpm build -j 1
cjpm test -j 1 2>&1 | tee "${CI_TEST_ROOT_LOG}"

# Compile outside the framework package so missing facade exports cannot hide
# behind same-package visibility or inferred return types.
step "external public API consumer"
python3 scripts/verify-public-api-consumer.py

# 3. sdl package tests.
step "sdl cjpm test"
(cd sdl && cjpm test -j 1 2>&1 | tee "${ROOT_DIR}/${CI_TEST_SDL_LOG}")

# 4. cuic build + test.
step "cuic build + test"
(cd tools/cuic && cjpm test -j 1 2>&1 | tee "${ROOT_DIR}/${CI_TEST_CUIC_LOG}" && cjpm build -j 1)

# 5. Source-owned public packages. Native Scene3D packages record a gap unless
# an accepted native supply directory is explicitly provided.
# The core must never depend on an optional package: installing chui must not install glass, a
# compute backend or a symbol set. The gate reads manifests, so a quiet addition fails here even if
# the documentation still says the right thing.
step "package boundary"
python3 scripts/check-package-boundary.py
python3 scripts/test-package-independence.py

step "source-owned package matrix"
bash scripts/test-chui-matrix.sh packages

step "GuardKit debug tests"
cjpm build -i -g -j 1
cjpm test -j 1 -g src/diagnostic 2>&1 | tee "${CI_TEST_GUARDKIT_LOG}"

step "external probe Option collision fixture"
bash scripts/verify-probe-option-disambiguation.sh

# 6. CLI and installed-distribution regression.
step "cuic CLI smoke"
bash tools/cuic/scripts/test-cli.sh

step "Harmony projection special-file rejection"
python3 scripts/test-harmony-file-types.py --cuic tools/cuic/target/release/bin/main

step "cuic install smoke"
bash tools/cuic/scripts/test-install.sh

# 7. Platform and security script tests.
step "macOS release audit failure-policy regression"
python3 scripts/test-macos-release-audit.py

step "Linux runtime metadata audit regression"
python3 scripts/test-linux-runtime-audit.py
python3 scripts/test-linux-runtime-assembly.py
python3 scripts/test-linux-source-sdk.py
python3 scripts/test-linux-desktop-install.py

step "iOS provisioning profile decoder"
bash scripts/test-ios-provisioning-profile.sh

step "license safety inventory"
python3 scripts/audit-license-safety.py

step "source network/control audit"
bash scripts/audit-network-control-surface.sh

step "privileged release exclusion"
bash scripts/verify-privileged-release-exclusion.sh

# A default release artifact must carry no platform diagnostics collection route. The contract
# type stays (a consumer that opts in still builds a receipt); the environment reads do not.
step "platform diagnostics release exclusion"
bash scripts/verify-platform-diagnostics-exclusion.sh

# 8. Public-surface checks.
step "diff check"
git diff --check

step "remote-mutation guard"
bash scripts/verify-ci-remote-mutation.sh
bash scripts/test-ci-remote-mutation.sh

step "version mirrors"
python3 scripts/test-version-mirrors.py

step "version channel declaration"
python3 scripts/version-channel.py --check
python3 scripts/test-version-channel.py

step "public-surface leak patterns"
python3 scripts/test-public-surface-audit.py

step "consumer binding check"
python3 scripts/test-consumer-binding.py

step "consumer build gate"
# The framework's own suite cannot see a consumer. This step builds one through its own
# documented entry and fails the lane when it no longer compiles; without a configured
# consumer manifest it records an explicit skip instead of a silent pass.
python3 scripts/test-consumer-build.py
python3 scripts/verify-consumer-build.py

step "release gate predicates"
python3 scripts/test-release-gate.py

step "public surface audit"
python3 scripts/audit-public-surface.py --allow-missing-policy

# The hosted audit lane (scripts/ci-audit.sh) must run the same commands as this file;
# test-ci-parity.py fails if either side drifts.
step "default SDK package identity"
python3 scripts/check-sdk-default.py

step "CI receipt fixtures and local/hosted parity"
python3 scripts/test-ci-receipt.py
python3 scripts/test-ci-parity.py

step "active file size guard (<4000 lines)"
find src sdl/src tools/cuic/src packages -name '*.cj' -print0 2>/dev/null \
  | xargs -0 wc -l \
  | awk '$2 != "total" && $1 >= 4000 {print; bad=1} END {exit bad}'

step "CangHui CI complete"
CI_COMPLETED=1
