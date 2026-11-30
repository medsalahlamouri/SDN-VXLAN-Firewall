#!/usr/bin/env python3
"""Manage drop rules on the Open vSwitch nodes through the Ryu REST API.

Rules are read from rules.yaml and pushed to every switch connected to the
controller as high-priority OpenFlow 1.3 flows with no action (= drop).

Usage:
    python firewall.py block   [--rule NAME]
    python firewall.py unblock [--rule NAME]
    python firewall.py list
"""

import argparse
import ipaddress
import logging
import os
import sys
from pathlib import Path

import requests
import yaml

DEFAULT_API_URL = "http://127.0.0.1:8080"
DEFAULT_RULES_FILE = Path(__file__).resolve().with_name("rules.yaml")
REQUEST_TIMEOUT = 5  # seconds

# Higher than the flows installed by simple_switch_13 (priority 0 and 1),
# so a firewall rule always wins over normal forwarding.
FIREWALL_PRIORITY = 50000
ETH_TYPE_IPV4 = 0x0800
IP_PROTOCOLS = {"icmp": 1, "tcp": 6, "udp": 17}

log = logging.getLogger("firewall")


class FirewallError(Exception):
    """Expected error, reported to the user without a traceback."""


# --------------------------------------------------------------------------- #
# Rules
# --------------------------------------------------------------------------- #
def parse_rule(raw: dict, index: int) -> dict:
    """Validate one entry of rules.yaml and build its OpenFlow match."""
    if not isinstance(raw, dict):
        raise FirewallError(f"rule #{index}: expected a mapping, got {raw!r}")

    name = raw.get("name") or f"rule-{index}"
    try:
        src = ipaddress.IPv4Address(raw["src"])
        dst = ipaddress.IPv4Address(raw["dst"])
    except KeyError as exc:
        raise FirewallError(f"rule '{name}': missing field {exc}") from None
    except ValueError as exc:
        raise FirewallError(f"rule '{name}': {exc}") from None

    protocol = str(raw.get("protocol", "")).lower()
    if protocol not in IP_PROTOCOLS:
        raise FirewallError(f"rule '{name}': protocol must be one of {', '.join(IP_PROTOCOLS)}")

    match = {
        "eth_type": ETH_TYPE_IPV4,
        "ipv4_src": str(src),
        "ipv4_dst": str(dst),
        "ip_proto": IP_PROTOCOLS[protocol],
    }

    port = raw.get("dst_port")
    if port is not None:
        if protocol == "icmp":
            raise FirewallError(f"rule '{name}': dst_port is only valid for tcp/udp")
        if not isinstance(port, int) or not 1 <= port <= 65535:
            raise FirewallError(f"rule '{name}': dst_port must be between 1 and 65535")
        match[f"{protocol}_dst"] = port

    description = f"{protocol} {src} -> {dst}" + (f":{port}" if port else "")
    return {"name": name, "description": description, "match": match}


def load_rules(path: Path, only: str | None = None) -> list[dict]:
    """Load and validate the rules file, optionally keeping a single rule."""
    try:
        data = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    except OSError as exc:
        raise FirewallError(f"cannot read {path}: {exc.strerror}") from None
    except yaml.YAMLError as exc:
        raise FirewallError(f"invalid YAML in {path}: {exc}") from None

    entries = data.get("rules") if isinstance(data, dict) else None
    if not isinstance(entries, list) or not entries:
        raise FirewallError(f"{path}: expected a non-empty 'rules' list")

    rules = [parse_rule(entry, i) for i, entry in enumerate(entries, start=1)]

    names = [rule["name"] for rule in rules]
    duplicates = {name for name in names if names.count(name) > 1}
    if duplicates:
        raise FirewallError(f"duplicate rule name(s): {', '.join(sorted(duplicates))}")

    if only:
        rules = [rule for rule in rules if rule["name"] == only]
        if not rules:
            raise FirewallError(f"no rule named '{only}' in {path}")
    return rules


# --------------------------------------------------------------------------- #
# Ryu REST API (ryu.app.ofctl_rest)
# --------------------------------------------------------------------------- #
class RyuClient:
    def __init__(self, base_url: str):
        self.base_url = base_url.rstrip("/")
        self.session = requests.Session()

    def _request(self, method: str, path: str, payload: dict | None = None):
        url = f"{self.base_url}{path}"
        log.debug("%s %s %s", method, url, payload or "")
        try:
            response = self.session.request(method, url, json=payload, timeout=REQUEST_TIMEOUT)
        except requests.ConnectionError:
            raise FirewallError(
                f"cannot reach the Ryu controller at {self.base_url} (is the lab running?)"
            ) from None
        except requests.Timeout:
            raise FirewallError(f"no answer from {url} after {REQUEST_TIMEOUT}s") from None

        if response.status_code != 200:
            detail = response.text.strip() or response.reason
            raise FirewallError(f"{method} {path} failed: HTTP {response.status_code} {detail}")
        return response

    def switches(self) -> list[int]:
        dpids = self._request("GET", "/stats/switches").json()
        if not dpids:
            raise FirewallError("no switch is connected to the controller")
        return sorted(dpids)

    def flows(self, dpid: int) -> list[dict]:
        return self._request("GET", f"/stats/flow/{dpid}").json().get(str(dpid), [])

    def _flow_mod(self, command: str, dpid: int, match: dict) -> None:
        body = {"dpid": dpid, "priority": FIREWALL_PRIORITY, "match": match, "actions": []}
        self._request("POST", f"/stats/flowentry/{command}", body)

    def add_drop(self, dpid: int, match: dict) -> None:
        self._flow_mod("add", dpid, match)

    def delete_drop(self, dpid: int, match: dict) -> None:
        # delete_strict removes only the flow with exactly this match and priority,
        # leaving the forwarding flows installed by the controller untouched.
        self._flow_mod("delete_strict", dpid, match)


# --------------------------------------------------------------------------- #
# Commands
# --------------------------------------------------------------------------- #
def cmd_block(client: RyuClient, rules: list[dict]) -> None:
    dpids = client.switches()
    for rule in rules:
        for dpid in dpids:
            client.add_drop(dpid, rule["match"])
        log.info("BLOCK   %-28s %s  (switches: %s)", rule["name"], rule["description"], dpids)


def cmd_unblock(client: RyuClient, rules: list[dict]) -> None:
    dpids = client.switches()
    for rule in rules:
        for dpid in dpids:
            client.delete_drop(dpid, rule["match"])
        log.info("UNBLOCK %-28s %s  (switches: %s)", rule["name"], rule["description"], dpids)


def format_flow(flow: dict) -> str:
    match = ", ".join(f"{key}={value}" for key, value in flow.get("match", {}).items()) or "*"
    actions = ", ".join(flow.get("actions", [])) or "DROP"
    return f"{flow['priority']:>8}  {flow['packet_count']:>8}  {match}  ->  {actions}"


def cmd_list(client: RyuClient) -> None:
    for dpid in client.switches():
        flows = sorted(client.flows(dpid), key=lambda flow: -flow["priority"])
        print(f"\nSwitch {dpid} ({len(flows)} flows)")
        print(f"{'PRIORITY':>8}  {'PACKETS':>8}  MATCH  ->  ACTIONS")
        for flow in flows:
            print(format_flow(flow))


# --------------------------------------------------------------------------- #
# CLI
# --------------------------------------------------------------------------- #
def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="SDN firewall: manage drop rules on Open vSwitch through Ryu.",
    )
    parser.add_argument(
        "--api-url",
        default=os.environ.get("RYU_API_URL", DEFAULT_API_URL),
        help="Ryu REST API base URL (env: RYU_API_URL, default: %(default)s)",
    )
    parser.add_argument(
        "--rules-file",
        type=Path,
        default=DEFAULT_RULES_FILE,
        help="YAML rules file (default: rules.yaml next to this script)",
    )
    parser.add_argument("-v", "--verbose", action="store_true", help="show API requests")

    commands = parser.add_subparsers(dest="command", required=True)
    for name, help_text in (
        ("block", "install the drop rules on every switch"),
        ("unblock", "remove the drop rules from every switch"),
    ):
        sub = commands.add_parser(name, help=help_text)
        sub.add_argument("--rule", metavar="NAME", help="apply a single rule from the file")
    commands.add_parser("list", help="show the active flows of every switch")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)-5s %(message)s",
        datefmt="%H:%M:%S",
    )
    client = RyuClient(args.api_url)
    try:
        if args.command == "list":
            cmd_list(client)
        else:
            rules = load_rules(args.rules_file, only=args.rule)
            action = cmd_block if args.command == "block" else cmd_unblock
            action(client, rules)
    except FirewallError as exc:
        log.error("%s", exc)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
