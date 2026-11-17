#!/usr/bin/env bash
# CangHui local CI: prepare SDL and run package, CLI, security and public-surface gates.
# Usage: bash scripts/ci.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

echo "==> CangHui CI on $(uname -s) ($(uname -m))"

# 1. Prepare the pinned macOS SDL runtime in sdl/.sdl3.
# bootstrap-macos.sh retargets the copies to this repository and re-signs them;
# a bare copy keeps the upstream install name and silently runs the host build.
if [[ -f sdl/.sdl3/libSDL3.dylib && -f sdl/.sdl3/libSDL3_ttf.dylib ]]; then
  echo "==> sdl/.sdl3 dylibs present"
else
  echo "==> preparing pinned SDL dylibs"
  bash scripts/bootstrap-macos.sh
fi
echo "==> verifying the pinned runtime identity"
python3 scripts/verify-sdl-provenance.py --local

# Keep ImageIO/CoreText on the system's image codecs. A broad Homebrew search
# path can replace identically named private OS libraries (including libpng).
# This CI owns only its child environment; never alter the caller's shell/profile.
if [[ -n "${DYLD_LIBRARY_PATH:-}" && "${DYLD_LIBRARY_PATH}" != "${ROOT_DIR}/sdl/.sdl3" ]]; then
  echo "==> scoping the CI dynamic-library search path to prepared SDL libraries"
fi
export DYLD_LIBRARY_PATH="${ROOT_DIR}/sdl/.sdl3"

echo "==> CI loader environment regression"
python3 scripts/test-ci-loader-env.py

echo "==> native dependency closure"
python3 scripts/verify-sdl-provenance.py

# 2. Root framework build and tests.
echo "==> root cjpm build + test"
cjpm build
cjpm test

# Compile outside the framework package so missing facade exports cannot hide
# behind same-package visibility or inferred return types.
echo "==> external public API consumer"
python3 scripts/verify-public-api-consumer.py

# 3. sdl package tests.
echo "==> sdl cjpm test"
(cd sdl && cjpm test)

# 4. cuic build + test.
echo "==> cuic build + test"
(cd tools/cuic && cjpm test && cjpm build)

# 5. Source-owned public packages. Native Scene3D packages record a gap unless
# an accepted native supply directory is explicitly provided.
echo "==> source-owned package matrix"
bash scripts/test-chui-matrix.sh packages

echo "==> GuardKit debug tests"
cjpm build -i -g
cjpm test -g src/diagnostic

echo "==> external probe Option collision fixture"
bash scripts/verify-probe-option-disambiguation.sh

# 6. CLI and installed-distribution regression.
echo "==> cuic CLI smoke"
bash tools/cuic/scripts/test-cli.sh

echo "==> Harmony projection special-file rejection"
python3 scripts/test-harmony-file-types.py --cuic tools/cuic/target/release/bin/main

echo "==> cuic install smoke"
bash tools/cuic/scripts/test-install.sh

# 7. Platform and security script tests.
echo "==> macOS release audit failure-policy regression"
python3 scripts/test-macos-release-audit.py

echo "==> Linux runtime metadata audit regression"
python3 scripts/test-linux-runtime-audit.py
python3 scripts/test-linux-runtime-assembly.py
python3 scripts/test-linux-source-sdk.py
python3 scripts/test-linux-desktop-install.py

echo "==> iOS provisioning profile decoder"
bash scripts/test-ios-provisioning-profile.sh

echo "==> license safety inventory"
python3 scripts/audit-license-safety.py

echo "==> source network/control audit"
bash scripts/audit-network-control-surface.sh

echo "==> privileged release exclusion"
bash scripts/verify-privileged-release-exclusion.sh

# 8. Public-surface checks.
echo "==> diff check"
git diff --check

echo "==> remote-mutation guard"
bash scripts/verify-ci-remote-mutation.sh
bash scripts/test-ci-remote-mutation.sh

echo "==> version mirrors"
python3 scripts/test-version-mirrors.py

echo "==> version channel declaration"
python3 scripts/version-channel.py --check
python3 scripts/test-version-channel.py

echo "==> public-surface leak patterns"
python3 scripts/test-public-surface-audit.py

echo "==> consumer binding check"
python3 scripts/test-consumer-binding.py

echo "==> release gate predicates"
python3 scripts/test-release-gate.py

echo "==> public surface audit"
python3 manual/skills/canghui-full-build/scripts/audit_public_surface.py

echo "==> CangHui CI complete"
