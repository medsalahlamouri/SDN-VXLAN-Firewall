# Lab shortcuts. Values from .env (if present) are exported to every command.
-include .env
export

COMPOSE ?= docker compose
PYTHON  ?= python3
RULE    ?=
RULE_ARG = $(if $(RULE),--rule $(RULE))

.DEFAULT_GOAL := help
.PHONY: help up down test firewall-block firewall-unblock firewall-list logs lint

help: ## Show the available targets
	@grep -hE '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-18s %s\n", $$1, $$2}'

up: ## Build and start the lab, wait until every service is healthy
	$(COMPOSE) up --build --detach --wait

down: ## Stop the lab and remove its containers and network
	$(COMPOSE) down --volumes --remove-orphans

test: ## Run every validation suite
	PYTHON=$(PYTHON) bash tests/run_all.sh

firewall-block: ## Install the drop rules (one rule: make firewall-block RULE=<name>)
	$(PYTHON) firewall.py block $(RULE_ARG)

firewall-unblock: ## Remove the drop rules (one rule: make firewall-unblock RULE=<name>)
	$(PYTHON) firewall.py unblock $(RULE_ARG)

firewall-list: ## Show the active OpenFlow flows on every switch
	$(PYTHON) firewall.py list

logs: ## Follow the logs of every service
	$(COMPOSE) logs --follow

lint: ## Run ruff, shellcheck and hadolint (same checks as the CI)
	ruff check . && ruff format --check .
	shellcheck -x nodes/*.sh tests/*.sh
	hadolint ryu/Dockerfile nodes/Dockerfile
