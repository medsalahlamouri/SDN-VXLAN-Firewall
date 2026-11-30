#!/usr/bin/env bash
# Data plane: the VXLAN tunnel exists on both nodes and carries traffic
# between the overlay addresses.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

vxlan_configured() {
    docker exec "$1" ip -d link show vxlan0 \
        | grep -Eq "vxlan id ${VXLAN_VNI} .*dstport ${VXLAN_PORT}"
}

vxlan_on_bridge() {
    docker exec "$1" ovs-vsctl port-to-br vxlan0 | grep -qx br-int
}

section "Overlay: VXLAN tunnel (VNI ${VXLAN_VNI}, UDP ${VXLAN_PORT})"

for node in ovs1 ovs2; do
    check "${node}: vxlan0 uses VNI ${VXLAN_VNI} and UDP port ${VXLAN_PORT}" vxlan_configured "${node}"
    check "${node}: vxlan0 is a port of br-int" vxlan_on_bridge "${node}"
done

check "ping ovs1 (${OVS1_OVERLAY_IP}) -> ovs2 (${OVS2_OVERLAY_IP})" ping_from ovs1 "${OVS2_OVERLAY_IP}"
check "ping ovs2 (${OVS2_OVERLAY_IP}) -> ovs1 (${OVS1_OVERLAY_IP})" ping_from ovs2 "${OVS1_OVERLAY_IP}"

finish
