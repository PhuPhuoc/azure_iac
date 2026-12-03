# Pre-apply gate. Nothing here applies prod on its own.
#
# ENV defaults to prod: `make check` / `make show` / `make apply` already mean
# prod, no need to type ENV=prod. Use ENV=dev (or the -dev targets) for dev.
SHELL := /bin/bash
ENV ?= prod
DIR := environments/$(ENV)
PLAN := /tmp/tf-preflight-$(ENV).tfplan
PLAN_JSON := /tmp/tf-preflight-$(ENV).plan.json
MARK := /tmp/tf-preflight-$(ENV).rotate-db
DESTROY_PLAN := /tmp/tf-destroy-aca-$(ENV).tfplan
CMS_PLAN := /tmp/tf-apply-cms-$(ENV).tfplan
CMS_JSON := /tmp/tf-apply-cms-$(ENV).plan.json
CMS_BLOCK := /tmp/tf-apply-cms-$(ENV).block

# The variable files preflight plans with: secrets.tfvars is optional.
VARS := -var-file=terraform.tfvars $(if $(wildcard $(DIR)/secrets.tfvars),-var-file=secrets.tfvars)

# Only printed when the caller needs a non-default env.
ENV_HINT := $(if $(filter prod,$(ENV)),, ENV=$(ENV))

D2 := d2
# TALA routes edges orthogonally and keeps container frames tight; dagre is the
# d2 default and turns to spaghetti once containers are involved.
DIAGRAM_LAYOUT ?= tala
DIAGRAMS := $(wildcard docs/diagrams/*.d2)

.PHONY: help check check-dev check-prod show apply apply-dev apply-prod fmt clean \
        destroy-aca rotate apply-cms diagrams diagrams-check diagrams-fmt \
        diagrams-share

help: ## list targets
	@grep -hE '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  make %-10s %s\n", $$1, $$2}'

# Exit 2 means "not initialised / not deployed": report it and stay green,
# because it is not a code error.
check: ## gate before apply (prod by default, ENV=dev for dev)
	@./preflight.sh $(ENV); s=$$?; \
	if [ $$s -eq 2 ]; then echo "-> not initialised or not deployed: not a code error"; exit 0; fi; \
	exit $$s

check-dev: ## gate for dev
	@./preflight.sh dev; s=$$?; \
	if [ $$s -eq 2 ]; then echo "-> dev is not deployed: not a code error"; exit 0; fi; \
	exit $$s

check-prod: ## gate for prod
	@./preflight.sh prod; s=$$?; \
	if [ $$s -eq 2 ]; then echo "-> prod is not initialised: not a code error"; exit 0; fi; \
	exit $$s

# A saved plan can only be read from the root module that produced it: run
# terraform from environments/$(ENV), never from the repo root.
show: ## read the plan produced by the last check (prod by default)
	@[ -f $(PLAN) ] || { echo "no plan at $(PLAN). Run: make check$(ENV_HINT)"; exit 1; }
	terraform -chdir=$(DIR) show -no-color $(PLAN) | less -R

# Apply the exact plan `make check` produced. Terraform refuses a stale plan
# (state changed since plan time) — that is a feature, do not work around it.
apply: ## apply the checked plan (prod by default, asks yes/no)
	@[ -f $(PLAN) ] || { echo "no plan at $(PLAN). Run: make check$(ENV_HINT) first."; exit 1; }
	@./preflight.sh --audit $(ENV) || true
	cd $(DIR) && terraform apply $(PLAN) && rm -f $(MARK)

apply-dev: ## apply the checked dev plan
	@$(MAKE) --no-print-directory apply ENV=dev

apply-prod: ## apply the checked prod plan
	@$(MAKE) --no-print-directory apply ENV=prod

# Destroy only the two Container Apps: every credential in state, the ACA
# environment, the database, the registry and the blob stay. The CMS health-gate
# record goes with them so the next apply runs the provisioner again (it would
# otherwise stay green when only the app is recreated).
destroy-aca: ## destroy only the CMS + landing Container Apps (keeps DB, ACR, secrets)
	@[ -f $(DIR)/terraform.tfvars ] || { echo "missing $(DIR)/terraform.tfvars"; exit 1; }
	@terraform -chdir=$(DIR) init -input=false -lockfile=readonly -lock-timeout=60s
	cd $(DIR) && terraform plan -destroy \
	  -input=false -lock-timeout=60s $(VARS) \
	  -target=module.cms.azurerm_container_app.headless_cms \
	  -target=module.cms.terraform_data.revision_health \
	  -target=module.landing.azurerm_container_app.landing \
	  -out=$(DESTROY_PLAN)
	cd $(DIR) && terraform apply $(DESTROY_PLAN)
	@rm -f $(DESTROY_PLAN) $(PLAN) $(PLAN_JSON)
	@echo "apps destroyed; secrets, database, registry and ACA environment untouched."
	@echo "next: make rotate$(ENV_HINT)"

# Rotate both credentials. Refuses to run while a Container App is still in
# state: with an app live the new DB password cannot be planned into its
# `secret` set (unknown set element -> "Provider produced inconsistent final
# plan"), which is why rotating with a live app needs two phases: rotate the
# server, then push the password and restart the revision.
#
# ACR: az renews the admin password; the provider reads it back on the next
# refresh, and the recreated app embeds it, so nothing else needs applying.
# Postgres: preflight plans only module.postgres (-replace random_password) and
# writes the marker that lets the gate allow exactly that resource; `make apply`
# then applies it. The next `make check` sees a known password and pushes it into
# both container apps.
rotate: ## rotate the ACR + Postgres admin passwords (run destroy-aca first)
	@cd $(DIR) && if terraform state list | grep -qE '^module\.(cms|landing)\.azurerm_container_app\.'; then \
	  echo "STOP: a Container App is still in state — run 'make destroy-aca$(ENV_HINT)' first." >&2; \
	  echo "      A live app needs two phases: rotate the server, then apply and restart the revision." >&2; \
	  exit 1; \
	fi
	@acr=$$(terraform -chdir=$(DIR) output -raw acr_name); \
	  [ -n "$$acr" ] || { echo "cannot read acr_name from the $(ENV) state (backend initialised?)" >&2; exit 1; }; \
	  echo "rotating the ACR admin password on $$acr"; \
	  az acr credential renew --name "$$acr" --password-name password -o none
	@./preflight.sh $(ENV) --rotate-db-password
	@$(MAKE) --no-print-directory apply ENV=$(ENV)

# Apply only module.cms and leave module.landing exactly as it is in state. Used
# while the landing image does not exist yet (or its CMS URL is not known).
# Do NOT comment the landing module out of main.tf instead: removing a resource
# block plans its destruction, and it drops the module's outputs.
#
# -target cannot be combined with a saved plan, so this makes its own plan. To
# keep the guarantee preflight gives, the plan is refused if it destroys or
# replaces anything (state-only terraform_data replacement excepted).
apply-cms: ## apply only module.cms (landing untouched; needs az login for the health gate)
	@[ -f $(DIR)/terraform.tfvars ] || { echo "missing $(DIR)/terraform.tfvars"; exit 1; }
	@terraform -chdir=$(DIR) init -input=false -lockfile=readonly -lock-timeout=60s
	cd $(DIR) && terraform plan -input=false -lock-timeout=60s $(VARS) \
	  -target=module.cms -out=$(CMS_PLAN)
	cd $(DIR) && terraform show -json $(CMS_PLAN) > $(CMS_JSON)
	@jq -r '.resource_changes[] | select((.change.actions|join(">")) != "no-op") | select(.type != "terraform_data" and (.change.actions|index("delete"))) | "BLOCK \(.change.actions|join(">"))  \(.address)"' $(CMS_JSON) > $(CMS_BLOCK)
	@if [ -s $(CMS_BLOCK) ]; then \
	  sed 's/^/  /' $(CMS_BLOCK); \
	  echo "refusing: the CMS-only plan destroys/replaces something. Run 'make check$(ENV_HINT)' and read the full plan." >&2; \
	  rm -f $(CMS_PLAN) $(CMS_JSON) $(CMS_BLOCK); \
	  exit 1; \
	fi
	cd $(DIR) && terraform apply $(CMS_PLAN)
	@rm -f $(CMS_PLAN) $(CMS_JSON) $(CMS_BLOCK)
	@echo "module.cms applied. landing is still absent from state."
	@echo "next: build+push landing with its CMS URL, bump landing_image_tag, then make check$(ENV_HINT) + make apply$(ENV_HINT)"

fmt: ## format the whole repo (modules/ and environments/)
	terraform fmt -recursive

clean: ## remove the temporary plan/json files in /tmp
	rm -f /tmp/tf-preflight-*.tfplan /tmp/tf-preflight-*.plan.json \
	  /tmp/tf-preflight-*.block /tmp/tf-preflight-*.block.real \
	  /tmp/tf-preflight-*.rotate-db /tmp/tf-destroy-aca-*.tfplan /tmp/tf-apply-cms-*

# Diagrams: docs/diagrams/*.d2 is the source, the .svg next to it is generated
# and committed so GitHub renders it. Install d2 once: https://d2lang.com
diagrams: ## render docs/diagrams/*.d2 to SVG (rewrites the committed .svg)
	@command -v $(D2) >/dev/null || { echo "$(D2) not installed: https://d2lang.com"; exit 1; }
	@for f in $(DIAGRAMS); do \
		$(D2) --layout $(DIAGRAM_LAYOUT) --pad 40 "$$f" "$${f%.d2}.svg" || exit 1; \
	done

diagrams-check: ## parse-check every diagram (no writes)
	@command -v $(D2) >/dev/null || { echo "$(D2) not installed: https://d2lang.com"; exit 1; }
	@for f in $(DIAGRAMS); do $(D2) validate "$$f" >/dev/null || exit 1; done
	@echo "diagrams: $$(echo $(DIAGRAMS) | wc -w) file(s) valid"

diagrams-share: ## render PNG (2x) + PDF copies for chat/print (needs Chrome)
	@bash docs/diagrams/share.sh

diagrams-fmt: ## rewrite docs/diagrams/*.d2 in canonical formatting
	@for f in $(DIAGRAMS); do $(D2) fmt "$$f" || exit 1; done
