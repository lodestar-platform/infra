# Workstation setup

- **When:** once on each computer you run these commands from.
- **Before you start:** a Debian or Ubuntu computer where you may use `sudo`, and accounts for Google Cloud and GitHub.
- **How long:** not measured.
- **Who:** the owner.

## 1. Workstation setup

Run from: anywhere. Goal: every tool is present and prints a version.

### 1.1 Google Cloud CLI, the auth plugin and kubectl

The CLI is installed from Google's package repository (see
<https://cloud.google.com/sdk/docs/install>). On Debian or Ubuntu it comes from an apt source.

**Duplicate apt source.** `sudo apt update` can warn that the Google Cloud SDK source is configured twice
(two files in `/etc/apt/sources.list.d/` naming the same repository). Keep exactly one. Find them, then
write the single correct line:

🔍 List every file that names the repository. (Added for completeness, not from the session.)

```bash
grep -rl 'packages.cloud.google.com/apt' /etc/apt/sources.list /etc/apt/sources.list.d/
```

✏️ Write the one source file (it replaces the file of the same name) and refresh. Delete any other file the
grep listed.

```bash
printf '%s\n' 'deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main' \
  | sudo tee /etc/apt/sources.list.d/google-cloud-sdk.list
sudo apt update
```

Expect: `apt update` runs with no "configured multiple times" warning. Why: two entries for one repository make
apt warn on every run and can hide a real error.

✏️ Install the GKE auth plugin. Without it every `kubectl` call to GKE fails with
`gke-gcloud-auth-plugin ... not found`.

```bash
sudo apt-get install google-cloud-cli-gke-gcloud-auth-plugin
```

(If you installed the CLI from the tarball instead of apt: `gcloud components install gke-gcloud-auth-plugin`.
`kubectl` can come the same way, `gcloud components install kubectl`, or from your package manager.)

🔍 Check all four tools.

```bash
gcloud version
gke-gcloud-auth-plugin --version
kubectl version --client
jq --version
```

Expect: a version for each. If a `gcloud` flag later reports "unrecognized", update the CLI
(`gcloud components update`, or apt) and rerun section 5.1.

### 1.2 The repository toolchain: helm, yq, kubectl (template) and OpenTofu (this repository)

Both repositories install their pinned tools into a local `./.tools` folder, each download checked against
a sha256. Nothing is installed system-wide.

✏️ In the template repository (Helm 4, yq, kubectl, the chart pins). Run from the template repository root.

```bash
scripts/tools.sh install
export PATH="${PWD}/.tools/bin:${PATH}"
```

(`scripts/tools.sh install helm4 external-secrets-chart` installs only what section 8 needs. Added for
completeness, not from the session: the owner's own install command for `yq`, `helm` and `kubectl` is not in
the record, so the no-argument form here is the documented one.)

✏️ In this repository (OpenTofu, tflint, checkov, bats, shellcheck, shfmt, gitleaks, actionlint, zizmor, pre-commit). Run from this repository's
root. It needs `uv`, `curl`, `make` and `bash`.

```bash
make tools
export PATH="${PWD}/.tools/bin:${PATH}"
tofu version
```

Expect: `OpenTofu v1.13.9`. Why `PATH` is set again in each new terminal: the tools live in the folder, not in
a system path.

`scripts/tools.sh -h` (or `--help`) prints the script's header (purpose, usage, environment variables and exit codes) and exits 0.
A missing or unknown command, or `--dry-run` alone, prints it on stderr and exits 2; any other failure exits 1.
Each download try gives up after 10 seconds without a connection or 300 seconds in all, and a transient error (a timeout, or HTTP 408, 429, 500, 502, 503, 504) is retried by curl 3 times, 5 seconds apart; a 404 is not. If it still fails, run `make tools` again.

### 1.3 GitHub CLI and login

`gh` is installed from GitHub's package repository (<https://cli.github.com/>), or with your package manager.

✏️ Log in as a repository admin (the settings script and `gh secret set` need admin rights).

```bash
gh auth login
```

Answer the prompts: GitHub.com, HTTPS, then **Login with a web browser**. This is the **device flow**: `gh`
prints a one-time code, you open the printed URL in a browser, type the code and approve. The terminal waits
until you do. If the browser step is skipped or the code expires, the command ends without a token; run it
again.

🔍 Prove it worked, and that you are an admin of the repository.

```bash
gh auth status
gh api "repos/${GH_REPO}" --jq .permissions.admin
```

Expect: "Logged in to github.com" and `true`. Why: the second command checks the right the later steps need,
not just the login. If it prints `false` or "Not Found", the account is not an admin or `GH_REPO` is wrong.

### 1.4 jq and yq

`jq` is used for filtering JSON (`kubectl get -o json`, `helm list --output json`, the RBAC check in section
12). `yq` comes with the template's tools (1.2) and is used to split the bootstrap manifests in section 7.
Both print a version: `jq --version`, `yq --version`.


### 1.5 Make targets and scripts

Run from this repository's root: `cd ~/Documents/projects/k8s/repo/lodestar-infra`. None of the targets below applies
anything, except `github-apply` (owner).

🔍 List the targets.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
make help
```

Expected: one line per target with its purpose; `make` with no target does the same.

✏️ Install the pinned toolchain: first see what it would do, then do it.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
make tools DRY_RUN=1
make tools
export PATH="${PWD}/.tools/bin:${PATH}"
```

Expected: the dry run lists each tool, its version and where it would go, and installs nothing; `make tools` installs
them into `./.tools`, each download checked against its sha256.

🔍 The dev loop. Each gate alone, then all of them. `init` is always `-backend=false`, so none of these reach the
cloud.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
make fmt
make tofu-validate
make lint
make test
make tofu-lint
make policy-check
make scripts-lint
make actions-check
make secrets-check
make names-check
make check
```

Expected: each ends without an error. `lint` is `tofu-lint` then `policy-check`; `test` runs `tofu test` per root and `bats tests/`;
`actions-check` is actionlint and zizmor (offline) over `.github/`; `secrets-check` is gitleaks over the git history; `names-check` fails on the names that break `NAMING.md`; `check` runs
`fmt`, `tofu-validate`, `lint`, `test`, `scripts-lint`, `secrets-check`, `actions-check` and `names-check`. The old names (`validate`, `tflint`, `checkov`, `shellcheck`, `secrets`, `actions`, `tools-dry-run`) still work until 2027-01-15; see [troubleshooting](../troubleshooting.md). Run `make check` before every push.

#### Every script in `scripts/`

| Script | Who runs it | How |
| --- | --- | --- |
| `tools.sh` | a person, or `make tools` and `make tools DRY_RUN=1` | `scripts/tools.sh [--dry-run] install [name...]`, `scripts/tools.sh list` |
| `policy.sh` | `make policy-check` (and `make lint`, `make check`) | `scripts/policy.sh check` |
| `github-apply.sh` | the owner, through `make github-apply`; it asks on the terminal, so a pipe no longer answers it (exit 2) | [github-settings-and-export.md](github-settings-and-export.md#apply-and-check-the-settings-as-code) |
| `github-import-ids.sh` | `make github-apply`; a person may run it | `scripts/github-import-ids.sh <org>` (read-only) |
| `github-settings-check.sh` | a person; CI in `plan.yml` and `drift.yml` | `scripts/github-settings-check.sh <org>` (read-only) |
| `ci-apply.sh` | CI only (`apply.yml`) | not run by hand |
| `ci-plan.sh` | CI only (`plan.yml`, `drift.yml`, `apply.yml`) | not run by hand |
| `ci-plan-policy.sh` | CI (`plan.yml`, `apply.yml`); also `github-apply.sh`, which runs it with every `allow_*` off | not run by hand |
| `ci-plan-encrypted.sh` | CI only (`plan.yml`, `apply.yml`) | not run by hand |
| `ci-changed.sh` | CI only (`plan.yml`, `apply.yml`) | not run by hand |
| `ci-superseded.sh` | CI only (`apply.yml`) | not run by hand |
| `ci-github-inputs.sh` | CI (`plan.yml`, `drift.yml`); `github-apply.sh` calls it | not run by hand |
| `lib/redaction.sh` | sourced by the CI scripts | internal; not run by hand |
| `lib/common.sh` | the people-run scripts, once each adopts it (none yet); never the CI scripts | internal; sourced, not run by hand: `source scripts/lib/common.sh; lib_init` |
| `safe_extract.py` | called by `tools.sh` (extracts the downloaded tool archives safely) | internal; not run by hand |
| `ci-privileged-roles.txt` | read by `ci-plan-policy.sh` | data, not a script |
