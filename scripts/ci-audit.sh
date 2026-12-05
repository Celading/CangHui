#!/usr/bin/env bash
# CangHui fast audit lane: every check that needs no Cangjie toolchain.
#
# This is the lane the hosted `audit` job runs on ubuntu-latest and the same commands the
# local `scripts/ci.sh` runs in its public-surface section (scripts/test-ci-parity.py fails
# if the two drift). A run ends with target/audit-receipt.json.
set -euo pipefail
export PYTHONDONTWRITEBYTECODE=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

CI_STEP_LOG="${CANGHUI_AUDIT_STEP_LOG:-$(mktemp -t canghui-audit-steps)}"
mkdir -p target
# A receipt from an earlier run must never be readable as this run's evidence.
rm -f target/audit-receipt.json
CI_COMPLETED=0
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

finish_audit() {
  local rc=$? now
  now="$(date +%s)"
  if [[ -n "${STEP_NAME}" ]]; then
    printf '%s\t%s\t%s\n' "${STEP_NAME}" "${rc}" "$(( now - STEP_START ))" >> "${CI_STEP_LOG}"
  fi
  if [[ ${rc} -eq 0 && ${CI_COMPLETED} -eq 1 ]]; then
    python3 scripts/ci-receipt.py \
      --steps "${CI_STEP_LOG}" \
      --note "audit lane: bash scripts/ci-audit.sh (no Cangjie toolchain, no build)" \
      --skip "build-test lane=not run here; the build/test lane produces its own receipt" \
      --out target/audit-receipt.json \
      || echo "==> ci-receipt: audit receipt could not be written (audit result stands)"
  else
    echo "==> audit failed at step: ${STEP_NAME} (exit ${rc})"
  fi
  exit "${rc}"
}
trap finish_audit EXIT

step "audit on $(uname -s) ($(uname -m))"
python3 scripts/check-sdk-default.py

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

step "public surface and interface/manual synchronization"
python3 scripts/audit-public-surface.py --allow-missing-policy

step "native dependency closure"
python3 scripts/verify-sdl-provenance.py

step "license safety inventory"
python3 scripts/audit-license-safety.py

step "consumer binding check"
python3 scripts/test-consumer-binding.py

step "consumer build gate"
# Downstream breakage has to be able to redden this lane: every other check here looks
# only inward, so a facade export that disappears stays green until a consumer builds.
# The fixtures need no toolchain. The real consumer build needs one, so it records an
# explicit skip when the host has no consumer manifest instead of passing silently.
python3 scripts/test-consumer-build.py
python3 scripts/verify-consumer-build.py

step "release gate predicates"
python3 scripts/test-release-gate.py

step "CI receipt fixtures"
python3 scripts/test-ci-receipt.py
python3 scripts/test-ci-parity.py

step "active file size guard (<4000 lines)"
find src sdl/src tools/cuic/src packages -name '*.cj' -print0 2>/dev/null \
  | xargs -0 wc -l \
  | awk '$2 != "total" && $1 >= 4000 {print; bad=1} END {exit bad}'

step "audit complete"
CI_COMPLETED=1
