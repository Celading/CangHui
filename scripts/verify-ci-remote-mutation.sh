#!/usr/bin/env bash
# Guard: CI configuration must never mutate remote state or require secrets.
#
# Scans the checked-in workflow files and scripts/ci.sh for steps that push, tag,
# merge, publish, sign or otherwise change a remote repository, for write-capable
# workflow permissions, and for secrets used by pull-request-triggered workflows.
# A missing workflow directory is reported as a material gap, not as a pass.
# Usage: bash scripts/verify-ci-remote-mutation.sh [repository-root]
set -euo pipefail

ROOT_DIR="$(cd "${1:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)"
cd "${ROOT_DIR}"

violations=0
scanned=0

fail() {
  printf 'FAIL %s\n' "$*" >&2
  violations=$((violations + 1))
}

scan_remote_mutation() {
  local file="$1"
  local pattern
  for pattern in \
    'git[[:space:]]+push' \
    'git[[:space:]]+tag[[:space:]]' \
    'git[[:space:]]+merge' \
    'gh[[:space:]]+release' \
    'gh[[:space:]]+pr[[:space:]]+merge' \
    'npm[[:space:]]+publish' \
    'notarytool[[:space:]]+submit' \
    'codesign[[:space:]]+.*--sign' \
    'ci-publish' \
    'ci-release'
  do
    if grep -nEI "${pattern}" "${file}" 2>/dev/null | grep -vqE '^[0-9]+:[[:space:]]*#'; then
      fail "${file}: remote-mutation step matching '${pattern}'"
    fi
  done
}

scan_write_permissions() {
  local file="$1"
  if grep -nE '^[[:space:]]*(contents|packages|id-token|pull-requests|actions|deployments|security-events):[[:space:]]*write' \
      "${file}" 2>/dev/null | grep -vqE '^[0-9]+:[[:space:]]*#'; then
    fail "${file}: write-capable workflow permission"
  fi
  if grep -nE '^[[:space:]]*permissions:[[:space:]]*write-all' "${file}" 2>/dev/null | grep -vqE '^[0-9]+:[[:space:]]*#'; then
    fail "${file}: permissions: write-all"
  fi
}

scan_fork_safety() {
  local file="$1"
  if grep -qE '^[[:space:]]*pull_request:' "${file}" 2>/dev/null \
      && grep -qE 'secrets\.' "${file}" 2>/dev/null; then
    fail "${file}: pull_request workflow references secrets"
  fi
}

scan_file() {
  local file="$1"
  scanned=$((scanned + 1))
  scan_remote_mutation "${file}"
  scan_write_permissions "${file}"
  scan_fork_safety "${file}"
}

if [[ -d .github/workflows ]]; then
  while IFS= read -r file; do
    scan_file "${file}"
  done < <(find .github/workflows -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) | sort)
else
  printf 'material-missing: no .github/workflows directory; only scripts/ci.sh is guarded\n'
fi

if [[ -f scripts/ci.sh ]]; then
  scan_file scripts/ci.sh
else
  fail "scripts/ci.sh: missing; the local replay route cannot be checked"
fi

if [[ "${violations}" -gt 0 ]]; then
  printf 'remote-mutation guard failed with %d violation(s)\n' "${violations}" >&2
  exit 1
fi

printf 'remote-mutation guard clean across %d file(s)\n' "${scanned}"
