#!/usr/bin/env bash
# Firewall: full block / unblock cycle driven through the Ryu REST API.
#   ping OK -> block -> ping dropped -> unblock -> ping OK
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RULE="icmp-ovs1-to-ovs2"
FIREWALL=("${PYTHON}" "${ROOT_DIR}/firewall.py")

# Never leave the lab blocked, even if a check fails or the script is interrupted
trap '"${FIREWALL[@]}" unblock --rule "${RULE}" >/dev/null 2>&1 || true' EXIT

drop_flow_present() {
    dump_flows ovs1 | grep 'priority=50000' | grep -q 'actions=drop'
}

section "Firewall: block / unblock cycle (rule ${RULE})"

check       "1. baseline: ping ovs1 -> ovs2 succeeds"        ping_from ovs1 "${OVS2_OVERLAY_IP}"
check       "2. firewall.py block installs the rule"         "${FIREWALL[@]}" block --rule "${RULE}"
check       "   drop flow (priority 50000) present on ovs1"  drop_flow_present
check_fails "3. ping ovs1 -> ovs2 is dropped"                ping_from ovs1 "${OVS2_OVERLAY_IP}"
check       "4. firewall.py unblock removes the rule"        "${FIREWALL[@]}" unblock --rule "${RULE}"
check_fails "   drop flow no longer present on ovs1"         drop_flow_present
check       "5. ping ovs1 -> ovs2 succeeds again"            ping_from ovs1 "${OVS2_OVERLAY_IP}"

finish
