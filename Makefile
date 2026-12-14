# Quality gates. Nothing here applies anything except the owner-only github-apply: init is always -backend=false, tests use mocks.
# Tools live in ./.tools (make tools); every tool home stays under ./.tools.
SHELL := /bin/bash
.DEFAULT_GOAL := help

export PATH := $(CURDIR)/.tools/bin:$(PATH)
export TFLINT_PLUGIN_DIR := $(CURDIR)/.tools/tflint-plugins
export TF_PLUGIN_CACHE_DIR := $(CURDIR)/.tools/tf-plugin-cache
export PRE_COMMIT_HOME := $(CURDIR)/.tools/pre-commit

# OpenTofu roots: every directory holding *.tf under bootstrap/, modules/, envs/ and github/.
ROOTS := $(sort $(patsubst %/,%,$(dir $(shell find bootstrap modules envs github -name '*.tf' -not -path '*/.terraform/*' 2>/dev/null))))
TF_DIRS := $(wildcard bootstrap modules envs github)
NO_ROOTS = echo "no OpenTofu roots yet"

.PHONY: help tools tools-dry-run fmt validate tflint checkov lint test shellcheck secrets actions names-check github-init github-apply check

help:
	@printf 'Available Makefile commands:\n'
	@printf '  %-14s %s\n' \
	  help "List these commands (the default)" \
	  tools "Install the pinned toolchain into ./.tools" \
	  tools-dry-run "Show what make tools would do, install nothing" \
	  fmt "tofu fmt -check" \
	  validate "tofu init -backend=false and tofu validate per root" \
	  tflint "tflint per root" \
	  checkov "checkov over the roots; tests excluded, a parse failure fails" \
	  lint "tflint, then checkov" \
	  test "tofu test per root with a tests/ directory, then bats tests/" \
	  shellcheck "shellcheck over scripts/*.sh" \
	  secrets "gitleaks over the git history" \
	  actions "actionlint and zizmor (offline) over .github/" \
	  names-check "Report the names that break NAMING.md (report-only for now)" \
	  github-init "Owner only, once: create the github/ root's empty encrypted state (tofu init)" \
	  github-apply "Owner only: guarded local apply of github/ (needs GITHUB_TOKEN)" \
	  check "Run all the gates: fmt, validate, lint, test, shellcheck, secrets, actions, names-check"

tools:
	@scripts/tools.sh install

tools-dry-run:
	@scripts/tools.sh --dry-run install

fmt:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@git ls-files -z -- $(TF_DIRS) | grep -zE '\.(tf|tftest\.hcl|tfmock\.hcl)$$' | xargs -0 tofu fmt -check
endif

validate:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@set -e; for d in $(ROOTS); do echo "==> validate $$d"; \
	  tofu -chdir="$$d" init -backend=false -input=false; tofu -chdir="$$d" validate; done
endif

tflint:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@tflint --config="$(CURDIR)/.tflint.hcl" --init
	@set -e; for d in $(ROOTS); do echo "==> tflint $$d"; \
	  tflint --config="$(CURDIR)/.tflint.hcl" --chdir="$$d"; done
endif

# checkov: tests are excluded; a failed check or a file it cannot parse fails the build.
checkov:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@scripts/checkov-gate.sh
endif

lint: tflint checkov

test:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@set -e; for d in $(ROOTS); do if [ -d "$$d/tests" ]; then echo "==> tofu test $$d"; \
	  tofu -chdir="$$d" test; fi; done
endif
	@if grep -rn --include='*.tf' --exclude-dir=.terraform 'google_secret_manager_secret_version' $(TF_DIRS); then \
	  echo "secret values must never go through OpenTofu"; exit 1; fi
	@bats tests/

shellcheck:
	@shellcheck scripts/*.sh

secrets:
	@gitleaks git --redact --no-banner .

# Workflow gates. zizmor runs offline so it needs no token and gives the same result locally and in CI.
actions:
	@actionlint
	@zizmor --offline --no-progress .github

# Report-only until the rename PRs land; the gate then turns blocking by dropping --report.
names-check:
	@scripts/names.sh check --report

github-init:
	@tofu -chdir=github init -input=false

github-apply:
	@scripts/github-apply.sh

check: fmt validate lint test shellcheck secrets actions names-check
