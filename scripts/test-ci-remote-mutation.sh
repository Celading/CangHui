#!/usr/bin/env bash
# Regression fixtures for scripts/verify-ci-remote-mutation.sh.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GUARD="${ROOT_DIR}/scripts/verify-ci-remote-mutation.sh"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/chui-ci-guard-XXXXXX")"
trap 'rm -rf "${SCRATCH}"' EXIT

failures=0

fixture() {
  local name="$1"
  local workflow="$2"
  local ci="$3"
  local directory="${SCRATCH}/${name}"
  mkdir -p "${directory}/scripts" "${directory}/.github/workflows"
  printf '%s\n' "${workflow}" > "${directory}/.github/workflows/ci.yml"
  printf '%s\n' "${ci}" > "${directory}/scripts/ci.sh"
  printf '%s' "${directory}"
}

expect_clean() {
  local name="$1"
  local directory
  directory="$(fixture "${name}" "$2" "$3")"
  if bash "${GUARD}" "${directory}" >"${SCRATCH}/${name}.log" 2>&1; then
    printf 'ok   %s: clean configuration accepted\n' "${name}"
  else
    printf 'FAIL %s: clean configuration rejected\n' "${name}"
    sed 's/^/       /' "${SCRATCH}/${name}.log"
    failures=$((failures + 1))
  fi
}

expect_violation() {
  local name="$1"
  local expected="$2"
  local directory
  directory="$(fixture "${name}" "$3" "$4")"
  if bash "${GUARD}" "${directory}" >"${SCRATCH}/${name}.log" 2>&1; then
    printf 'FAIL %s: violation accepted\n' "${name}"
    failures=$((failures + 1))
  elif grep -qF "${expected}" "${SCRATCH}/${name}.log"; then
    printf 'ok   %s: failed on %s\n' "${name}" "${expected}"
  else
    printf 'FAIL %s: failed without reporting %s\n' "${name}" "${expected}"
    sed 's/^/       /' "${SCRATCH}/${name}.log"
    failures=$((failures + 1))
  fi
}

CLEAN_JOB='jobs:
  audit:
    steps:
      - run: bash scripts/ci.sh'

expect_clean clean "permissions:
  contents: read
${CLEAN_JOB}" 'set -euo pipefail
echo local replay'

expect_violation push "remote-mutation step matching 'git[[:space:]]+push'" \
"permissions:
  contents: read
${CLEAN_JOB}" 'git push origin HEAD'

expect_violation tag "git[[:space:]]+tag" \
"permissions:
  contents: read
${CLEAN_JOB}" 'git tag v0.19.0'

expect_violation release "gh[[:space:]]+release" \
"permissions:
  contents: read
${CLEAN_JOB}" 'gh release create v0.19.0 --notes x'

expect_violation signature "codesign" \
"permissions:
  contents: read
${CLEAN_JOB}" 'codesign --sign "Developer ID" app'

expect_violation write-permissions "write-capable workflow permission" \
"permissions:
  contents: write
${CLEAN_JOB}" 'echo local replay'

expect_violation fork-secrets "pull_request workflow references secrets" \
"on:
  pull_request:
jobs:
  audit:
    steps:
      - run: echo \${{ secrets.TOKEN }}" 'echo local replay'

if [[ "${failures}" -gt 0 ]]; then
  printf 'ci remote-mutation guard tests failed: %d\n' "${failures}" >&2
  exit 1
fi
printf 'ci remote-mutation guard tests passed\n'
