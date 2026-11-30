#!/usr/bin/env bash
# Control plane: the Ryu REST API answers and both switches are managed
# by the controller over OpenFlow 1.3.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

switches_registered() {
    api_get /stats/switches | "${PYTHON}" -c \
        'import json, sys; sys.exit(0 if {1, 2} <= set(json.load(sys.stdin)) else 1)'
}

bridge_is_openflow13() {
    docker exec "$1" ovs-vsctl get bridge br-int protocols | grep -q OpenFlow13
}

controller_connected() {
    docker exec "$1" ovs-vsctl get controller br-int is_connected | grep -q true
}

# simple_switch_13 installs a table-miss flow (priority 0 -> CONTROLLER) as soon
# as a switch connects: this proves that Ryu is actually programming the switch.
table_miss_installed() {
    dump_flows "$1" | grep 'priority=0' | grep -q CONTROLLER
}

section "Controller: Ryu API and OpenFlow 1.3 sessions"

check "Ryu REST API answers on ${RYU_API_URL}" wait_for_api
check "Ryu reports switches 1 and 2 as connected" switches_registered

for node in ovs1 ovs2; do
    check "${node}: bridge restricted to OpenFlow 1.3" bridge_is_openflow13 "${node}"
    check "${node}: controller connection is up" controller_connected "${node}"
    check "${node}: table-miss flow installed by the controller" table_miss_installed "${node}"
done

finish
