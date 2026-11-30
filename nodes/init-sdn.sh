#!/usr/bin/env bash
# Bootstraps one Open vSwitch node:
#   1. starts OVSDB and ovs-vswitchd (userspace datapath, no kernel module needed)
#   2. creates the OpenFlow 1.3 bridge br-int
#   3. creates a VXLAN interface towards the peer node and plugs it into br-int
#   4. assigns the overlay IP and connects the bridge to the Ryu controller
set -euo pipefail

: "${NODE_ID:?NODE_ID must be set}"
: "${CONTROLLER_IP:?CONTROLLER_IP must be set}"
: "${REMOTE_IP:?REMOTE_IP must be set}"
: "${OVERLAY_IP:?OVERLAY_IP must be set}"
OPENFLOW_PORT="${OPENFLOW_PORT:-6653}"
OVERLAY_PREFIX="${OVERLAY_PREFIX:-24}"
OVERLAY_MTU="${OVERLAY_MTU:-1450}"
VXLAN_VNI="${VXLAN_VNI:-100}"
VXLAN_PORT="${VXLAN_PORT:-4789}"
UNDERLAY_IF="${UNDERLAY_IF:-eth0}"

BRIDGE="br-int"
DPID="$(printf '%016x' "${NODE_ID}")"

log() { echo "[ovs${NODE_ID}] $*"; }

log "Starting Open vSwitch"
mkdir -p /var/run/openvswitch /etc/openvswitch
if [[ ! -f /etc/openvswitch/conf.db ]]; then
    ovsdb-tool create /etc/openvswitch/conf.db /usr/share/openvswitch/vswitch.ovsschema
fi
# --detach returns only once each daemon is ready, so no sleep is needed.
ovsdb-server /etc/openvswitch/conf.db \
    --remote=punix:/var/run/openvswitch/db.sock \
    --pidfile --detach --log-file
ovs-vsctl --no-wait init
ovs-vswitchd --pidfile --detach --log-file

log "Creating bridge ${BRIDGE} (DPID ${DPID}, OpenFlow 1.3, fail-mode secure)"
# fail_mode=secure: if the controller is unreachable the switch keeps its
# installed rules instead of falling back to an unfiltered learning switch.
ovs-vsctl --if-exists del-br "${BRIDGE}"
ovs-vsctl add-br "${BRIDGE}" \
    -- set bridge "${BRIDGE}" datapath_type=netdev protocols=OpenFlow13 \
       fail_mode=secure other-config:datapath-id="${DPID}"

log "Creating VXLAN tunnel to ${REMOTE_IP} (VNI ${VXLAN_VNI}, UDP ${VXLAN_PORT})"
ip link del vxlan0 2>/dev/null || true
ip link add vxlan0 type vxlan id "${VXLAN_VNI}" dstport "${VXLAN_PORT}" \
    remote "${REMOTE_IP}" dev "${UNDERLAY_IF}"
ip link set vxlan0 mtu "${OVERLAY_MTU}" up
ovs-vsctl add-port "${BRIDGE}" vxlan0

log "Assigning overlay address ${OVERLAY_IP}/${OVERLAY_PREFIX}"
ip addr replace "${OVERLAY_IP}/${OVERLAY_PREFIX}" dev "${BRIDGE}"
ip link set "${BRIDGE}" mtu "${OVERLAY_MTU}" up

log "Connecting to controller tcp:${CONTROLLER_IP}:${OPENFLOW_PORT}"
ovs-vsctl set-controller "${BRIDGE}" "tcp:${CONTROLLER_IP}:${OPENFLOW_PORT}"

ovs-vsctl show
log "Node ready"

# Keep the container running. With "init: true" in Compose, SIGTERM is
# forwarded here and the container stops immediately.
exec sleep infinity
