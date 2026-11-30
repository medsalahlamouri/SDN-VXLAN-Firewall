#!/usr/bin/env bash
# Runs every validation script and prints a summary.
# Exit code: 0 if every suite passes, 1 otherwise.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITES=(test_controller.sh test_overlay.sh test_firewall.sh)

results=()
failed=0
for suite in "${SUITES[@]}"; do
    if bash "${TESTS_DIR}/${suite}"; then
        results+=("PASS  ${suite}")
    else
        results+=("FAIL  ${suite}")
        failed=1
    fi
done

printf '\n== Summary ==\n'
printf '  %s\n' "${results[@]}"
exit "${failed}"
