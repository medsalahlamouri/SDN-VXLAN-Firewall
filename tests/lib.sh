#!/usr/bin/env bash
# Shared helpers for the validation scripts. Sourced, not executed.
# shellcheck disable=SC2034  # variables are used by the scripts that source this file

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Same defaults as docker-compose.yml, overridable through .env
if [[ -f "${ROOT_DIR}/.env" ]]; then
    set -a
    # shellcheck disable=SC1091
    source "${ROOT_DIR}/.env"
    set +a
fi
RYU_API_URL="${RYU_API_URL:-http://127.0.0.1:${RYU_API_PORT:-8080}}"
OVS1_OVERLAY_IP="${OVS1_OVERLAY_IP:-10.0.0.1}"
OVS2_OVERLAY_IP="${OVS2_OVERLAY_IP:-10.0.0.2}"
VXLAN_VNI="${VXLAN_VNI:-100}"
VXLAN_PORT="${VXLAN_PORT:-4789}"
PYTHON="${PYTHON:-python3}"
export RYU_API_URL

FAILURES=0

if [[ -t 1 ]]; then
    GREEN=$'\e[32m' RED=$'\e[31m' BOLD=$'\e[1m' RESET=$'\e[0m'
else
    GREEN="" RED="" BOLD="" RESET=""
fi

section() { printf '\n%s== %s ==%s\n' "${BOLD}" "$*" "${RESET}"; }
pass()    { printf '  %sPASS%s  %s\n' "${GREEN}" "${RESET}" "$*"; }
fail()    { printf '  %sFAIL%s  %s\n' "${RED}" "${RESET}" "$*"; FAILURES=$((FAILURES + 1)); }

# check "description" command...        -> PASS if the command succeeds
check() {
    local description="$1"; shift
    if "$@" >/dev/null 2>&1; then pass "${description}"; else fail "${description}"; fi
}

# check_fails "description" command...  -> PASS if the command fails
check_fails() {
    local description="$1"; shift
    if "$@" >/dev/null 2>&1; then fail "${description}"; else pass "${description}"; fi
}

api_get() { curl -sf --max-time 3 "${RYU_API_URL}$1"; }

wait_for_api() {
    local attempt
    for attempt in $(seq 1 30); do
        api_get /stats/switches >/dev/null && return 0
        echo "  waiting for the Ryu API (${attempt}/30)..." >&2
        sleep 2
    done
    return 1
}

ping_from() { docker exec "$1" ping -c 3 -W 2 "$2"; }

dump_flows() { docker exec "$1" ovs-ofctl -O OpenFlow13 dump-flows br-int; }

# Prints the result and exits with 1 if any check failed
finish() {
    if ((FAILURES > 0)); then
        printf '\n%sFAIL%s  %d check(s) failed\n' "${RED}" "${RESET}" "${FAILURES}"
        exit 1
    fi
    printf '\n%sPASS%s  all checks passed\n' "${GREEN}" "${RESET}"
}
