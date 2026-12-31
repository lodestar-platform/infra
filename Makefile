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

# V=1 make <target> and make <target> V=1 (V is run-wide, like DRY_RUN) run the scripts with INFRA_VERBOSE=1: they print each read command too (the ▷ lines), masked.
ifneq ($(filter 1 true yes on,$(V)),)
export INFRA_VERBOSE := 1
endif

.PHONY: help tools fmt tofu-validate tofu-lint policy-check lint test scripts-lint secrets-check actions-check names-check docs-check docs-style-check registry-check github-init github-apply check

help:
	@printf 'Available Makefile commands:\n'
	@printf '  %-14s %s\n' \
	  help "List these commands (the default)" \
	  tools "Install the pinned toolchain into ./.tools (DRY_RUN=1: show what it would do, install nothing; V=1: print each download as a ▷ line)" \
	  fmt "tofu fmt -check" \
	  tofu-validate "tofu init -backend=false and tofu validate per root" \
	  tofu-lint "tflint per root" \
	  policy-check "checkov over the roots; tests excluded, a parse failure fails; V=1: print each read as a ▷ line" \
	  lint "tofu-lint, then policy-check" \
	  test "tofu test per root with a tests/ directory, then bats tests/" \
	  scripts-lint "shellcheck over scripts/*.sh, scripts/lib/*.sh and tests/*.bats, then shfmt -d (never rewrites) over the scripts" \
	  secrets-check "gitleaks over the git history" \
	  actions-check "actionlint and zizmor (offline) over .github/" \
	  names-check "Fail on the names that break NAMING.md (V=1: print each git read as a ▷ line)" \
	  docs-check "Check the Markdown pages (tools/docs-check.json) and that the copied checker is unedited" \
	  docs-style-check "Check how the Markdown pages are written (markdownlint, in a container; needs Docker)" \
	  registry-check "Check the project registry (registry/projects/): schema, unique names, no identifiers" \
	  github-init "Owner only, once: create the github/ root's empty encrypted state (tofu init)" \
	  github-apply "Owner only: guarded local apply of github/ (needs GITHUB_TOKEN; V=1: print each read as a ▷ line)" \
	  check "Run all the gates: fmt, tofu-validate, lint, test, scripts-lint, secrets-check, actions-check, names-check, docs-check, docs-style-check, registry-check"

# make tools DRY_RUN=1 passes --dry-run to scripts/tools.sh.
tools:
	@scripts/tools.sh $(if $(filter 1,$(DRY_RUN)),--dry-run )install

fmt:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@git ls-files -z -- $(TF_DIRS) | grep -zE '\.(tf|tftest\.hcl|tfmock\.hcl)$$' | xargs -0 tofu fmt -check
endif

tofu-validate:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@set -e; for d in $(ROOTS); do echo "==> tofu-validate $$d"; \
	  tofu -chdir="$$d" init -backend=false -input=false; tofu -chdir="$$d" validate; done
endif

tofu-lint:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@tflint --config="$(CURDIR)/.tflint.hcl" --init
	@set -e; for d in $(ROOTS); do echo "==> tflint $$d"; \
	  tflint --config="$(CURDIR)/.tflint.hcl" --chdir="$$d"; done
endif

# policy-check: tests are excluded; a failed check or a file it cannot parse fails the build.
policy-check:
ifeq ($(ROOTS),)
	@$(NO_ROOTS)
else
	@scripts/policy.sh check
endif

lint: tofu-lint policy-check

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
	@env -u INFRA_VERBOSE bats tests/

# shfmt skips tests/*.bats: shfmt -ln bats also rewrites `;` into newlines, which is more than whitespace (I4b ruling).
scripts-lint:
	@shellcheck scripts/*.sh scripts/lib/*.sh tests/*.bats
	@shfmt -d -i 2 -ci scripts/*.sh scripts/lib/*.sh

secrets-check:
	@gitleaks git --redact --no-banner .

# Workflow gates. zizmor runs offline so it needs no token and gives the same result locally and in CI.
actions-check:
	@actionlint
	@zizmor --offline --no-progress .github

# Blocking: a violation exits 1. To list without failing: scripts/names.sh check --report.
names-check:
	@scripts/names.sh check

# tools/docs_check.py and tools/naming_copy.py are sealed copies from the organization's .github repository.
docs-check:
	@python3 -I tools/naming_copy.py check tools/docs_check.py
	@python3 -I tools/naming_copy.py check tools/naming_copy.py
	@python3 -I tools/docs_check.py

# markdownlint-cli2 v0.25.0. Nothing updates this pin by itself: take the digest of the new version from Docker Hub.
MARKDOWNLINT_IMAGE := davidanson/markdownlint-cli2@sha256:b08223e17462fa15145e5ec429cd965cda4f9bc006ead6cd4dacc7de1a4edb06

# The container reads the checkout and nothing else: no network, no write access, no rights.
docs-style-check:
	@command -v docker >/dev/null || { echo "docs-style-check needs Docker" >&2; exit 127; }
	@docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges \
	  -v "$(CURDIR):/workdir:ro" $(MARKDOWNLINT_IMAGE) '**/*.md'

# The Python of the pinned checkov: its hash-pinned requirements hold PyYAML and jsonschema.
registry-check:
	@.tools/uv-tools/checkov/bin/python -I scripts/registry_check.py

github-init:
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@tofu -chdir=github init -input=false

github-apply:
	@mkdir -p "$(TF_PLUGIN_CACHE_DIR)"
	@scripts/github-apply.sh

check: fmt tofu-validate lint test scripts-lint secrets-check actions-check names-check docs-check docs-style-check registry-check

# Old target names, kept as aliases until 2027-01-15: warn on stderr, then run the new target.
define alias
	@echo '⚠ make $@ is now make $(1) (the old name goes on 2027-01-15)' >&2
	@$(MAKE) --no-print-directory $(1)
endef
.PHONY: validate tflint checkov shellcheck secrets actions tools-dry-run
validate:
	$(call alias,tofu-validate)
tflint:
	$(call alias,tofu-lint)
checkov:
	$(call alias,policy-check)
shellcheck:
	$(call alias,scripts-lint)
secrets:
	$(call alias,secrets-check)
actions:
	$(call alias,actions-check)
tools-dry-run:
	$(call alias,tools DRY_RUN=1)
