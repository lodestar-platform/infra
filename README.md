<img src="https://raw.githubusercontent.com/lodestar-platform/.github/main/brand/icons/infra-256.png" alt="" width="112" align="right">

# lodestar-infra

The shared platform for Kynosura and the fullstack template, as code: a GKE cluster and the
Cloudflare edge in front of it, written in OpenTofu.

CI validates, lints and runs mock-provider tests without cloud credentials. After a merge to `main`, `apply.yml`
plans the changed env root, and applies exactly that plan only once the owner approves it in GitHub (see
[Applying](#applying)). The agent that wrote this code never applies it. The bootstrap roots and imports stay by hand:
see [`docs/operations/deploy/first-import.md`](docs/operations/deploy/first-import.md).

## Layout

| Path | Contents |
| --- | --- |
| `bootstrap/` | The remote-state bucket and key and every CI identity (planner and applier) of the non-production project, with `bootstrap/prod/` for the production project; applied by hand only |
| `registry/` | The [registry of projects](registry/README.md): one file per project, its schema; the generator in `pipelines` reads it, and `deploy` runs that |
| `modules/` | Reusable modules, each with a `tofu test` file using mock providers |
| `modules/gcp-platform-secret` | Secret containers for non-app namespaces (the Cloudflare tunnel token) with one conditional access grant each; see [operations runbook 8.6](docs/operations/setup/cluster-bootstrap-and-secrets.md#86-the-cloudflare-tunnel-token-cloudflared-namespace) |
| `modules/gcp-openbao-unseal` | The Cloud KMS key that unseals OpenBao and the alert on it, used by `bootstrap/` only; see [OpenBao unseal key](docs/operations/setup/openbao-unseal-key.md) |
| `modules/gcp-openbao-alerts` | Alerts on OpenBao's log lines, used by `bootstrap/` only (off by default); see [OpenBao alerts](docs/operations/setup/openbao-alerts.md) |
| `modules/gcp-platform-alerts` | Alerts on the platform's watches, on a changed policy and on the nightly copies, used by `bootstrap/` only (off by default); see [platform alerts](docs/operations/setup/platform-alerts.md) |
| `modules/gcp-platform-backups` | The buckets for Velero and the `deploy` bundle and their identities, used by `bootstrap/` only (off by default); see [platform backups](docs/operations/setup/platform-backups.md) |
| `modules/gcp-state-backend` | The state bucket and its KMS key, used by `bootstrap/` and `bootstrap/prod/` |
| `modules/gcp-gke-connect-role` | The custom role that lets a deployer reach the cluster's DNS endpoint, created once per project |
| `envs/apps/` | The root for the apps cluster, composed from the modules |
| `envs/prod/` | The root for the production project and its regional cluster; built by the [production runbook](docs/operations/setup/production-project-and-state.md) |
| `docs/` | Plans, decisions, the import runbook, the hardening runbook, the [CI identity runbook](docs/operations/setup/ci-identity.md) and the [operations runbook](docs/operations/README.md) of every manual step, and the [scripts page](docs/operations/scripts.md) (conventions, library, exit codes, merge protocol, how to write a script) |
| `tools/` | `pins.tsv` (pinned, checksum-verified toolchain) and hash-pinned Python requirements |
| `scripts/` | `tools.sh` installer and its safe archive extractor; `github-settings-check.sh` (verifies the GitHub settings OpenTofu does not manage; the rest live in `github/`); `ci-plan.sh` (the CI plan summary); `ci-changed.sh` (which roots a change touches); `ci-plan-encrypted.sh`, `ci-plan-policy.sh`, `ci-apply.sh` and `ci-superseded.sh` (the apply flow's checks); `scripts-skeleton.sh` (the template of a new script) |
| `tests/` | Bats tests for the installer, the settings script, the CI scripts, the redaction library and the data-stream contracts (stdout and summary text) |
| `.github/` | Workflows (CI, PR title, PR labels, Scorecard, Plan, Drift, Apply), Dependabot and the pull request template |

## Prerequisite

[`uv`](https://docs.astral.sh/uv/) on your PATH (the installer uses it for Python tools), plus `curl`,
`make` and `bash`. Everything else is installed into `./.tools`, never system-wide.

## Commands

| Command | What it does |
| --- | --- |
| `make` / `make help` | List these commands; this is the default, it runs no gate |
| `make tools` | Install the pinned toolchain into `./.tools` (each download checked against its sha256) |
| `make tools DRY_RUN=1` | Show what `make tools` would do, install nothing |
| `make fmt` | `tofu fmt -check` |
| `make tofu-validate` | `tofu init -backend=false` and `tofu validate` per root |
| `make lint` | `tofu-lint` (tflint per root), then `policy-check` (checkov) |
| `make test` | `tofu test` per root with a `tests/` directory, then `bats tests/` |
| `make actions-check` | actionlint and zizmor (offline) over `.github/` |
| `make names-check` | Fail on the names that break [NAMING.md](NAMING.md) |
| `make docs-check` | Check the Markdown pages: links, anchors, indexes, page heads, commands and paths, shell blocks |
| `make registry-check` | Check the [project registry](registry/README.md) |
| `make check` | Run all the gates: all of the above, plus `scripts-lint` (shellcheck) and `secrets-check` (gitleaks over the git history) |

With no OpenTofu roots yet, each target prints `no OpenTofu roots yet` and succeeds.

## CI

`.github/workflows/ci.yml` runs on pull requests, on pushes to `main` and on demand. It installs the same
pinned tools with `make tools`, then runs these `make check` gates: fmt, validate, tflint, checkov,
`tofu test`, bats, shellcheck, the names check, the page check and the registry check. It has no cloud credentials and never
applies anything. Its last job, **`CI OK`**, fails unless every other job passed: it is the required check,
together with **`PR title (Conventional Commits)`** from `pr-title.yml`. `pr-labels.yml` labels a pull request with its
origin and kind; the labels only inform and are not a required check. `scorecard.yml` publishes an OpenSSF
Scorecard weekly.

Secrets, workflows and new dependencies are checked by the job `Baseline`, which every repository of the organization
shares. It comes from [`pipelines`](https://github.com/lodestar-platform/pipelines) at a released version. `secrets-check`
and `actions-check` find the same faults before a push.

The IaC security scan is its own step (`IaC security scan (checkov)`, `make policy-check`): test files are excluded, and a failed check or a file checkov cannot parse fails the build.

zizmor runs offline, so its online audits (impostor-commit, known-vulnerable-actions) are skipped: the
action SHA pins are not network-verified in CI. zizmor also exits 0 on a workflow it cannot parse; actionlint, which
`make check` and CI run too, catches that.

The repository settings, the `main` ruleset and the `apply-*` environments are code in [`github/`](github/README.md).
The owner applies them locally (`make github-init` once, then `make github-apply`); CI plans them and runs
`scripts/github-settings-check.sh`, which verifies the settings OpenTofu does not manage.

After that, `main` takes pull requests only: squash merges, both checks green and up to date, no force
push, no deletion, no bypass. Secret scanning with push protection, Dependabot alerts and security updates,
and private vulnerability reporting are switched on by the organization's code security baseline.

### Plans and drift (read-only, keyless)

`plan.yml` posts a plan summary (counts and resource addresses, never values) to the job summary of pull
requests from this repository; `drift.yml` plans `main` every Monday and opens or updates one issue
per root with drift ("Drift detected in envs/apps", "Drift detected in envs/prod", "Drift detected in github") and
closes it when a run finds no changes. Both use a read-only Workload Identity identity (`modules/gcp-ci-planner`),
plan with `-lock=false`, never print or upload the plan, and succeed without planning until the owner
has applied the identity and set the repository secrets: see [`docs/operations/setup/ci-identity.md`](docs/operations/setup/ci-identity.md).
They never apply anything; `apply.yml` (below) does, after the owner's approval.

### Provider updates

Dependabot's `opentofu` ecosystem opens a weekly grouped pull request for each root (`github/` excepted) and module, bumping the
exact `google` pin and its `.terraform.lock.hcl`. Review it like any change: CI runs validate and the
mock-provider tests. If it ever fails to keep the lock files right, bump by hand about monthly:
change the pin, then run `tofu providers lock -platform=linux_amd64 -platform=darwin_arm64` in each
root and module.

## Applying

`envs/apps` and `envs/prod` change through CI, once the rollout is done
([`docs/operations/deploy/ci-apply-rollout.md`](docs/operations/deploy/ci-apply-rollout.md#9-the-rollout), section 9):

1. A pull request that touches a root shows its plan: open the check `Plan envs/<root>`, then the run's summary. Review it and
   merge; a pull request needs no approval. A failed plan does not block the merge, because only `CI OK` and the title are
   required: look at it yourself. Pull requests of Dependabot and of forks get no plan; there the plan on `main` is the first.
2. On `main`, `apply.yml` plans the changed root again as the read-only planner, checks the plan against the policy
   guards (no destroy, privileged IAM or identity change without an explicit input on a manual run), and uploads the
   encrypted plan. The guards run only here: a pull request can be green and its run on `main` red.
3. The owner reviews the summary and approves the run in the GitHub environment `apply-<root>`.
4. The applier applies exactly that plan, and a verify plan must report `No changes`. The run comments on the merged
   PR; a failure opens the issue "Apply failed in envs/<root>".

Dry runs (`mode=plan`), the `allow_*` inputs, `APPLY_MODE`, failures and the rollout are in
[`docs/operations/deploy/ci-apply-flow.md`](docs/operations/deploy/ci-apply-flow.md).

By hand, always: the `bootstrap/` and `bootstrap/prod/` roots (the state backend and every CI identity), after each merge
that changes them ([the steps](docs/operations/deploy/ci-apply-rollout.md#8-the-bootstrap-reminder)), and imports and
other one-off steps. [`docs/operations/deploy/first-import.md`](docs/operations/deploy/first-import.md) bootstraps the state bucket once, then plans,
reviews and applies the import of `envs/apps` (variables go in git-ignored `*.tfvars` files). Its later changes,
such as the security baseline of [`docs/operations/deploy/gke-hardening.md`](docs/operations/deploy/gke-hardening.md), were applied by hand
before CI applies existed; those runbooks' by-hand commands stay valid until the rollout's step 4.

### Break-glass

Only a lock to clear? That is [force-unlock](docs/operations/debug.md#7-force-unlock-break-glass), without the steps below.

When CI can't apply (GitHub Actions or the applier is down), the owner applies by hand, with
their own login, following the same runbooks: plan into a file, review it with the runbook's checks, apply that
file, delete it, then plan again for `No changes`. First set `APPLY_MODE` to `plan` (merges then only plan, and
dry runs still work), reject any waiting run, and open an issue that says why break-glass was used. Afterwards, a dry
run must report `No changes` before `APPLY_MODE` goes back to `apply` (`root=prod` for production):

```sh
unset GH_REPO
LODESTAR_REPO="$(git remote get-url origin | sed -E 's#^.*github\.com[:/]##; s#\.git$##')"
gh variable set APPLY_MODE --body plan -R "${LODESTAR_REPO}"
gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=apps -f mode=plan
```

A lock left by an interrupted CI apply: [`docs/operations/debug.md`](docs/operations/debug.md#7-force-unlock-break-glass),
section 7.

The step-by-step guides live in the fullstack template repository: `wiki/gke-cluster-setup.md` and
`wiki/cloudflare-setup.md`.

## Licence

Apache-2.0, see `LICENSE`.
