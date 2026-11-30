# SDN VXLAN Firewall

**A software-defined network lab with a VXLAN overlay and a dynamic firewall driven through the Ryu REST API**

[![CI](https://github.com/medsalahlamouri/SDN-VXLAN-Firewall/actions/workflows/ci.yml/badge.svg)](https://github.com/medsalahlamouri/SDN-VXLAN-Firewall/actions/workflows/ci.yml)
![Docker Compose](https://img.shields.io/badge/Docker%20Compose-v2-2496ED?logo=docker&logoColor=white)
![Ryu](https://img.shields.io/badge/Ryu-4.34-E95420)
![Open vSwitch](https://img.shields.io/badge/Open%20vSwitch-3.3-0E5A8A)
![OpenFlow](https://img.shields.io/badge/OpenFlow-1.3-555555)
![Python](https://img.shields.io/badge/Python-3.11-3776AB?logo=python&logoColor=white)
![License](https://img.shields.io/badge/license-Apache%202.0-green)

SDN VXLAN Firewall runs a **Ryu controller** and **two Open vSwitch nodes** linked by a **VXLAN tunnel**, all deployed with one Docker Compose command. A small command-line tool turns the rules of a YAML file into **OpenFlow 1.3 drop flows** and installs or removes them **at runtime through the controller's REST API**, without restarting anything.

---

## Features

- **Centralised control plane**: Ryu (`simple_switch_13` + `ofctl_rest`) programs both switches over OpenFlow 1.3.
- **VXLAN overlay**: a Layer 2 segment (`10.0.0.0/24`, VNI 100) stretched between two nodes over a separate Docker underlay network.
- **Dynamic firewall**: `block`, `unblock` and `list` commands; rules match source, destination, protocol (ICMP/TCP/UDP) and an optional destination port.
- **Precise removal**: `unblock` uses `delete_strict`, so only the firewall flow is removed and the forwarding flows stay in place.
- **Fail-secure switches**: `fail_mode=secure` keeps the installed rules if the controller goes down, instead of falling back to an unfiltered learning switch.
- **Reduced exposure**: the unauthenticated REST API is published on `127.0.0.1` only, the OpenFlow port stays on the internal network, and the controller runs as a non-root user.
- **Automated validation**: 3 test suites (controller, overlay, firewall) with clear PASS/FAIL output, run in GitHub Actions together with ruff, ShellCheck and Hadolint.

---

## Architecture

```mermaid
flowchart TB
    CLI["firewall.py<br/>rules.yaml"]

    subgraph HOST["Docker host"]
        subgraph UNDERLAY["Underlay network 172.33.0.0/24"]
            RYU["Ryu controller<br/>172.33.0.10<br/>simple_switch_13 + ofctl_rest"]
            OVS1["ovs1<br/>172.33.0.11<br/>br-int (DPID 1)<br/>overlay 10.0.0.1"]
            OVS2["ovs2<br/>172.33.0.12<br/>br-int (DPID 2)<br/>overlay 10.0.0.2"]
        end
    end

    CLI -- "REST API<br/>127.0.0.1:8080" --> RYU
    RYU -. "OpenFlow 1.3<br/>TCP 6653" .-> OVS1
    RYU -. "OpenFlow 1.3<br/>TCP 6653" .-> OVS2
    OVS1 <== "VXLAN tunnel<br/>VNI 100, UDP 4789" ==> OVS2
```

| Component | Technology | Role |
|---|---|---|
| Controller | Ryu 4.34 on Python 3.11 | Learns MAC addresses, installs forwarding flows, exposes the flow tables over REST |
| Switches | Open vSwitch 3.3 (userspace datapath) | Bridge `br-int` restricted to OpenFlow 1.3, one per node |
| Overlay | Linux VXLAN interface attached to `br-int` | Encapsulates overlay Ethernet frames in UDP over the underlay network |
| Firewall | Python CLI (`requests`, `PyYAML`) | Converts YAML rules into drop flows pushed through `ofctl_rest` |
| Orchestration | Docker Compose | Static addressing, healthchecks, start-up order |

### How a packet is filtered

1. `firewall.py block` sends `POST /stats/flowentry/add` to Ryu for every connected switch.
2. Ryu translates the request into an OpenFlow `FLOW_MOD` with priority **50000** and **no action** (drop).
3. The rule outranks the forwarding flows installed by `simple_switch_13` (priority 1) and the table-miss flow (priority 0), so matching packets are dropped at the first switch they enter.
4. `firewall.py unblock` sends `delete_strict` with the same match and priority: only that flow is removed.

---

## Addressing plan

| Item | Value |
|---|---|
| Underlay network (Docker bridge) | `172.33.0.0/24` |
| Ryu controller | `172.33.0.10` |
| ovs1 / ovs2 (underlay) | `172.33.0.11` / `172.33.0.12` |
| ovs1 / ovs2 (overlay, on `br-int`) | `10.0.0.1/24` / `10.0.0.2/24` |
| VXLAN Network Identifier (VNI) | `100` |
| VXLAN UDP port | `4789` (IANA) |
| Overlay MTU | `1450` (1500 minus 50 bytes of VXLAN encapsulation) |
| OpenFlow channel | TCP `6653`, internal network only |
| Ryu REST API | `127.0.0.1:8080` on the host |
| Datapath IDs | `0000000000000001` (ovs1), `0000000000000002` (ovs2) |

Every value can be changed in a `.env` file (see [`.env.example`](.env.example)).

---

## Quick start

**Prerequisites**: Docker Engine or Docker Desktop with Compose v2, Python 3.10+, `make` (optional).

```bash
git clone https://github.com/medsalahlamouri/SDN-VXLAN-Firewall.git
cd SDN-VXLAN-Firewall

# Optional: override addresses or ports
cp .env.example .env

# Firewall CLI dependencies
pip install -r requirements.txt

# Build and start the lab (waits until all services are healthy)
make up            # or: docker compose up --build --detach --wait

# Run the validation suites
make test          # or: bash tests/run_all.sh
```

Stop the lab with `make down`. All targets are listed by `make help`.

---

## Firewall usage

Rules live in [`rules.yaml`](rules.yaml):

```yaml
rules:
  - name: icmp-ovs1-to-ovs2
    src: 10.0.0.1
    dst: 10.0.0.2
    protocol: icmp

  - name: ssh-ovs2-to-ovs1
    src: 10.0.0.2
    dst: 10.0.0.1
    protocol: tcp
    dst_port: 22
```

```bash
python firewall.py block                           # install every rule on every switch
python firewall.py block --rule icmp-ovs1-to-ovs2  # install a single rule
python firewall.py list                            # show the flow tables
python firewall.py unblock                         # remove every rule
```

```text
$ python firewall.py block
14:34:42 INFO  BLOCK   icmp-ovs1-to-ovs2            icmp 10.0.0.1 -> 10.0.0.2  (switches: [1, 2])
14:34:42 INFO  BLOCK   ssh-ovs2-to-ovs1             tcp 10.0.0.2 -> 10.0.0.1:22  (switches: [1, 2])

$ python firewall.py list
Switch 1 (6 flows)
PRIORITY   PACKETS  MATCH  ->  ACTIONS
   50000         6  dl_type=2048, nw_src=10.0.0.1, nw_dst=10.0.0.2, nw_proto=1  ->  DROP
   50000         0  dl_type=2048, nw_src=10.0.0.2, nw_dst=10.0.0.1, nw_proto=6, tp_dst=22  ->  DROP
       1         6  in_port=LOCAL, dl_src=ae:e7:da:c8:91:48, dl_dst=66:2d:8e:f3:90:44  ->  OUTPUT:1
       ...
       0        30  *  ->  OUTPUT:CONTROLLER
```

The `PACKETS` column counts the packets dropped by each rule.

- The controller URL comes from `RYU_API_URL` (default `http://127.0.0.1:8080`) or `--api-url`.
- Rules are validated before anything is sent: IPv4 addresses, protocol, port range, duplicate names.
- Rules are one-way: `icmp-ovs1-to-ovs2` also drops the ICMP replies that ovs1 sends to ovs2, so a ping in either direction fails while the rule is active.
- Rules are pushed to the switches connected at that moment. A switch that is reconnecting keeps its previous rules (fail-secure); run the command again once it is back.
- Errors (controller unreachable, invalid rule, HTTP error) are reported in one line with exit code `1`.

---

## Validation

`make test` runs the three suites below and exits with `1` if any check fails.

| Suite | Check | Command used | Expected result |
|---|---|---|---|
| `test_controller.sh` | REST API reachable | `curl /stats/switches` | HTTP 200 |
| | Both switches registered | `curl /stats/switches` | `[1, 2]` |
| | OpenFlow version | `ovs-vsctl get bridge br-int protocols` | `OpenFlow13` |
| | Controller session | `ovs-vsctl get controller br-int is_connected` | `true` |
| | Switch programmed by Ryu | `ovs-ofctl dump-flows br-int` | table-miss flow `priority=0 → CONTROLLER` |
| `test_overlay.sh` | Tunnel parameters | `ip -d link show vxlan0` | `vxlan id 100 … dstport 4789` |
| | Tunnel attached to the bridge | `ovs-vsctl port-to-br vxlan0` | `br-int` |
| | Overlay connectivity | `ping 10.0.0.2` / `ping 10.0.0.1` | replies in both directions |
| `test_firewall.sh` | Baseline | `ping 10.0.0.2` from ovs1 | replies |
| | Block | `firewall.py block --rule icmp-ovs1-to-ovs2` | drop flow with priority 50000 on ovs1 |
| | Traffic dropped | `ping 10.0.0.2` from ovs1 | no reply |
| | Unblock | `firewall.py unblock --rule icmp-ovs1-to-ovs2` | drop flow removed |
| | Traffic restored | `ping 10.0.0.2` from ovs1 | replies |

```text
== Firewall: block / unblock cycle (rule icmp-ovs1-to-ovs2) ==
  PASS  1. baseline: ping ovs1 -> ovs2 succeeds
  PASS  2. firewall.py block installs the rule
  PASS     drop flow (priority 50000) present on ovs1
  PASS  3. ping ovs1 -> ovs2 is dropped
  PASS  4. firewall.py unblock removes the rule
  PASS     drop flow no longer present on ovs1
  PASS  5. ping ovs1 -> ovs2 succeeds again

PASS  all checks passed
```

Useful commands for manual inspection:

```bash
docker exec ovs1 ovs-vsctl show
docker exec ovs1 ovs-ofctl -O OpenFlow13 dump-flows br-int
docker exec ovs1 ping -c 3 10.0.0.2
make logs
```

---

## Repository structure

```
SDN-VXLAN-Firewall/
├── docker-compose.yml        # controller + 2 switches, underlay network, healthchecks
├── .env.example              # addresses, VNI, port, MTU, API port
├── Makefile                  # up, down, test, firewall-*, logs, lint
│
├── firewall.py               # firewall CLI (block / unblock / list)
├── rules.yaml                # firewall rules
├── requirements.txt          # CLI dependencies
│
├── ryu/                      # controller image (Python 3.11, pinned dependencies)
├── nodes/                    # Open vSwitch image and node bootstrap script
│   └── init-sdn.sh           # OVS daemons, br-int, VXLAN tunnel, controller connection
│
├── tests/                    # validation suites and runner
└── .github/workflows/ci.yml  # lint + lab integration tests
```

---

## Roadmap

### 1. Firewall

- **Rule reconciliation**: a small Ryu application that re-applies `rules.yaml` whenever a switch (re)connects, so no switch can miss a rule.
- **Richer matches**: source ports, subnets (CIDR), and allow-list policies with a default-deny rule.
- **Audit trail**: log every rule change with its author and time, and export the drop counters.

### 2. Security of the control plane

- **TLS on the OpenFlow channel** between Ryu and the switches.
- **Authenticated API**: put the REST API behind a reverse proxy with authentication.

### 3. Topology

- **Multi-tenant overlay**: one VNI per tenant, isolated from each other.
- **Additional nodes**: full-mesh VXLAN between three or more switches.

---

## Author

- **Mohamed Salah Lamouri**: [LinkedIn](https://www.linkedin.com/in/mohamedsalahlamouri)

## License

Released under the [Apache 2.0](LICENSE) license.
