# GitHub settings, the release App and the live-config export

## 9. GitHub repository settings and the release App

The organization's GitHub settings (repository settings, rulesets, environments, the Actions policy) are code in
`github/`: see [`github/README.md`](../../../github/README.md). The owner applies them locally (`make github-init`
once, then `make github-apply`; the commands are in [Apply and check the settings as code](#apply-and-check-the-settings-as-code)). CI plans them and runs `scripts/github-settings-check.sh` through the read-only
App (`plan.yml` on pull requests, `drift.yml` weekly). The check only reads; it prints `OK`, `FAIL` or `SKIP` per
check and verifies what OpenTofu does not manage:

- organization: 2FA required, no default repository permission, members cannot change visibility or delete
  repositories; the Actions policy and the workflow token permissions (a `SKIP` without `admin:org`)
- the "lodestar baseline" code security configuration: enforced, attached to every public repository, the default
  for new ones, and with the dependency graph, Dependabot alerts and security updates, private vulnerability
  reporting, secret scanning and push protection enabled
- Pages build type, the required check names of every ruleset against the workflow job names, the release-tags
  bypass, the required reviewers of the environments, the template's variables, the public images, and the merge
  settings against `github/merge-settings.json`
- the shared checks of every repository against [`github/shared-checks.json`](../../../github/shared-checks.json)
  (`shared-checks`: [`github/README.md`](../../../github/README.md#the-shared-checks-of-each-repository))

Sections 9.1 to 9.5 set what `github/` does not manage: the template repository's variables, whose values are
identifiers kept out of git, and the release GitHub App with its key. `scripts/github-settings-check.sh` verifies
them. Run from: anywhere, with `gh` logged in as an organization owner and `GH_REPO` naming the template repository.
Do not run the template's `scripts/github-settings.sh --apply` on the organization's repositories: it would overwrite
settings that `github/` manages. The script itself refuses on repositories where `SETTINGS_AS_CODE=true`, which
`github/` sets on every organization repository.

### Apply and check the settings as code

All commands run from this repository's root: `cd ~/Documents/projects/k8s/repo/lodestar-infra`. Applies are the
owner's (owner); CI never applies `github/`.

The state inputs are two variables, the bucket and the key of the state backend. Both are private: keep them in your
shell or an untracked `github/*.local.tfvars`, never in a tracked file.

Set them in **every new terminal**, before `make github-init` and before each `make github-apply`. Both are already in
your untracked `envs/apps/terraform.tfvars`; these lines read them from there and print only how long they are:

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
export TF_VAR_state_bucket="$(sed -n 's/^state_bucket *= *"\(.*\)"$/\1/p' envs/apps/terraform.tfvars)"
export TF_VAR_state_kms_key_id="$(sed -n 's/^state_kms_key_id *= *"\(.*\)"$/\1/p' envs/apps/terraform.tfvars)"
printf 'bucket %s, key %s characters\n' "${#TF_VAR_state_bucket}" "${#TF_VAR_state_kms_key_id}"
export PATH="${PWD}/.tools/bin:${PATH}"
```

Expected: two numbers above 0. A 0 means that the file or the line is missing: take the value from the bootstrap
(`tofu -chdir=bootstrap output`) and export it by hand.

Only when a command reports a Google login error: `gcloud auth application-default login`. Expected: a browser login.

**Once: `make github-init`** (owner). It creates the root's empty encrypted state (`tofu init`). The CI identity is
read-only and cannot, so this is yours. It is safe to repeat.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
make github-init
```

Expected: `OpenTofu has been successfully initialized!`.

**Each apply: `make github-apply`** (owner). The token is a fine-grained personal access token limited to the
organization, with a 1-day expiry. Create it once as in [`github/README.md`](../../../github/README.md#applying-owner); for each
later apply open it under Settings, Developer settings, Fine-grained tokens and click **Regenerate token** with a one-day
expiry. **Regenerating gives a new value and keeps the old permissions.** To add one, click **Edit**, then **Add permissions**: GitHub adds it as **Read-only**, so set it to **Read and write**, then click **Update**. An edit keeps the
token's value and counts at once. Never use `gh auth token` for this, and never widen `gh`'s scopes: its default scopes cannot read the
organization's Actions policies, and `admin:org` would apply in every organization the login reaches.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
read -rs GITHUB_TOKEN
export GITHUB_TOKEN
make github-apply
unset GITHUB_TOKEN TF_VAR_state_bucket TF_VAR_state_kms_key_id
```

The two state inputs above must be set in the same terminal; without them the run stops at `init`
([troubleshooting](../troubleshooting.md#14-troubleshooting-index)).

Expected: `read -rs` waits silently: paste the token, press Enter. `make github-apply` derives the private inputs (never
printed), generates the import blocks (an environment that is new in `repositories.tf` sets `import_enabled = false`, so it is created, not imported; see [`github/README.md`](../../../github/README.md#imports)), plans, prints `Plan: N to import, N to add, ...` (with `, N to move` only when `moved` blocks apply), one `move <from> -> <to>` line per move, one line per change and the policy
result, then asks `Type apply to continue:`. Only `apply` applies the saved plan; anything else prints `✗ not confirmed (the answer was not apply); nothing was changed` on stderr, then `Not applied.`, exits 0 and applies
nothing. The answer is read from the terminal only: a pipe (`yes apply | make github-apply`) no longer answers it, and with no
terminal the script prints `github-apply.sh: ✗ Not applied: no terminal. ...` and exits 2 before `tofu init`. A policy hit exits before anything is applied (a destroy, for instance: [teardown.md](../teardown.md)). If you stop
before `unset`, run it anyway; the token also expires by itself.

**What you will see** (all of it on stderr except the plan and apply lines): a banner first, before any GitHub call or token check:

```text
github-apply: <org>, <N> repositories
<repository> · <branch>@<revision> (clean|dirty)
<date and time, UTC>
command: scripts/github-apply.sh [--allow-destroy]
```

(a box on a terminal, plain lines otherwise, a `::group::` in GitHub Actions; `INFRA_BANNER=box|plain|group|off` picks one), then `github-apply.sh: repositories: <names>`. The names come from `github/repositories.tf`, so the banner needs no GitHub call. Then one `==>` step per phase: `inputs`, `init` (the import blocks and `tofu init`), `plan` (counts, change lines, policy), `confirm`, `apply`, `after-check`. Each finished step adds a `✓` line and the run ends with the result table:

```text
result step
✓      inputs: token set, terminal found, private inputs derived
✓      init: import blocks written and validated, backend initialized
✓      plan: Plan: 0 to import, 0 to add, 1 to change, 0 to destroy, 0 to replace; policy: no hits
✓      confirm: apply typed
✓      apply: the saved plan applied
✓      after-check: no changes
✓ 6 checks passed (95s)
```

Run-wide variables (each also has a flag where the script takes options):

| Variable | Effect |
| --- | --- |
| `INFRA_BANNER=box\|plain\|group\|off` | the banner form |
| `INFRA_ASCII=1` | ASCII symbols instead of `✓ ✗ ⚠ ▶ ▷` |
| `V=1` on make, `INFRA_VERBOSE=1`, or `--verbose` (`-v`) on the script | print each read command (`gh api` reads, `tofu plan`, `show`, `validate`, `checkov`, `git`) as a masked `▷ cmd` line on stderr before it runs; stdout stays data. Off by default; a `▶` line still marks a command that changes something |

`github-import-ids.sh` also prints its `tofu init -backend=false` and `tofu validate` as `▷` lines: that init is a read, because it writes only into the script's own temporary `TF_DATA_DIR` (no backend, `-lockfile=readonly`), unlike the real `tofu init` of `github-apply.sh`, which writes `.terraform` and prints no `▷` line.

Example: `V=1 make github-apply` (or `make github-apply V=1`, or `scripts/github-apply.sh --verbose`) shows `▷ tofu -chdir=github plan -no-color -input=false -out=...` before the plan runs. A token or secret in an argument is masked in the `▷` line like in the `▶` lines.

**The after-check.** After a successful apply the script runs one more read-only plan with the same inputs and `-detailed-exitcode`; the apply counts as done only when that plan is empty. It costs one more state read plus the GitHub reads of a plan, about as long as the first plan (the table shows the total time). A decline also ends with the table of the steps that passed. The after-check plan runs with `-lock=false`, as the CI plans do, because it only reads. It does not run when you decline, when the policy hits, or when the apply fails.

| Line | Meaning | Exit |
| --- | --- | --- |
| `✓ after-check: no changes` | the live settings match the code | 0 |
| `✗ after-check: the apply left changes: N to add, M to change, K to destroy` | the apply finished but a plan still wants changes | 1 |
| `✗ after-check: the plan failed (...)` | the check itself did not run to an answer (a tofu error or a timeout after 900 s); it is never read as "no changes" | 1 |

The first two failures are in the [troubleshooting index](../troubleshooting.md#14-troubleshooting-index).

**A planned destroy: `scripts/github-apply.sh --allow-destroy`.** By default `make github-apply` runs with every `INFRA_ALLOW_*` off,
so a plan that deletes any `github_*` object (a repository, a ruleset, an environment or its deployment policy, an Actions
setting) prints `github-destroy` lines and `Policy: hit; nothing was applied.`, then the hint `A planned destroy needs --allow-destroy: ...`, and exits 3. When the delete is intended (a planned rename or removal of a GitHub object),
read each `delete` line of the plan first, then run the script directly with the same token routine:

```bash
read -rs GITHUB_TOKEN
export GITHUB_TOKEN
scripts/github-apply.sh --allow-destroy
unset GITHUB_TOKEN
```

The flag allows GitHub deletes only; a cloud destroy, a privileged-IAM change and an identity change still stop it. Expected: the
policy result `Policy: no hits.`, then `This plan destroys N GitHub objects (listed above).` and the prompt `Type destroy to continue:`. Only `destroy` applies the saved plan; any other answer prints `Not applied.` and exits 0.
A plan with no deletes still asks for `apply`, with or without the flag.

If the inputs script stops with `::error::no organization admin id could be read`, the token cannot list the organization's
admins: see [troubleshooting](../troubleshooting.md#14-troubleshooting-index).

Two scripts are part of that flow, and you can run each by hand with your own `gh auth login` (they only read):

| Script | What it does | Run by hand |
| --- | --- | --- |
| `scripts/github-import-ids.sh` | writes the untracked `github/imports.local.tf`: the import blocks that need a numeric ID (rulesets, deployment policies); `make github-apply` runs it for you | `scripts/github-import-ids.sh <org>` |
| `scripts/github-settings-check.sh` | checks the settings OpenTofu does not manage and prints `OK`, `FAIL` or `SKIP` per check, never a value; CI runs it in `plan.yml` and `drift.yml` | `scripts/github-settings-check.sh <org>` |

🔍 Run the check locally (read-only; a `SKIP` means your login lacks `admin:org`).

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh auth status
scripts/github-settings-check.sh "<org>"
```

Expected: one line per check; no `FAIL`. A `FAIL` names the setting that differs: fix it in `github/` (or, for the
template's variables, in 9.1 to 9.5) and apply.

The verdict lines are the script's stdout (CI cats them into the step summary); messages, warnings and errors go to stderr. Exit codes: 0 no
check failed, 1 a check failed, 2 an unknown option (`-h` prints the usage and exits 0), 127 a missing `gh`, `curl` or `jq`
(`github-settings-check.sh: ✗ gh not found; run make tools`). Every GitHub read has a 60 s limit: one that times out is tried again (up to 3 tries)
with `⚠ gh failed (exit 124), attempt 2 of 3 in 10s` on stderr; an HTTP error such as 403 is never retried. A read that times out on every try gives
`FAIL <check>: timed out` for that check (never `OK` or `SKIP`); the other checks still run and the exit is 1.

`FAIL <check>: cannot read the repository list` (for `code-security`, `pages`, `ruleset-contexts` or `environment-reviewers`)
means the organization's repository list could not be read or came back empty, so nothing was checked for that
check; the script exits 1. See the troubleshooting index (section 14).

🔍 Generate the import blocks alone, to see what the apply will import.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
scripts/github-import-ids.sh "<org>"
```

Expected: the number of blocks written to `github/imports.local.tf` (git-ignored), as the only line on stdout (`wrote N import blocks`). Messages go to stderr; `-h` prints the usage.

The file is written to a temp file and renamed over `github/imports.local.tf` only after every call succeeded, so a failed run leaves the previous file untouched. A failed read stops the script with `github-import-ids.sh: ✗ cannot list ...` on stderr and exit 1; a missing `gh` or `jq` is exit 127, an unknown option exit 2. Each read has a 60 s limit: one that times out is tried again (up to 3 tries) with `⚠ gh failed (exit 124), attempt 2 of 3 in 10s` on stderr, a timeout that persists is an error (`timed out listing ...`, even on a private repository), and an HTTP error is never retried (see the [troubleshooting index](../troubleshooting.md#14-troubleshooting-index)). Only a private repository whose rulesets cannot be read counts as having none.

After the entries are collected the script checks its own work twice. First the number of entries written must equal the number of objects it found (`import blocks: wrote N, expected M` is exit 1, and the old file is kept). That catches a write or format slip between the resources found and the blocks written; it is not an independent check of GitHub. Then it runs `tofu validate` on the `github/` root: the root is not initialized at this point (CI and `make github-apply` run the script before `init`), so it first runs `tofu init -backend=false -input=false -lockfile=readonly` into a temporary `TF_DATA_DIR` (providers only, a network read under a 120 s limit, using `TF_PLUGIN_CACHE_DIR` when set, which it creates if missing). The real backend and state are never touched. The init runs before the file is replaced. `tofu validate` runs under a 120 s limit and is never retried. A validate error is `✗ tofu validate failed for the github root`, a timeout is `✗ tofu validate timed out for the github root`; tofu's diagnostics come above it (they hold no secrets: validate reads no state and no variable). In both cases the previous `github/imports.local.tf` is put back byte for byte, or removed when there was none, so a failed run leaves things as they were. `tofu` is now a required tool (`make tools`).

### 9.1 The vars-file

The settings script sets repository and environment variables from a file kept **outside** the repository
(it refuses a path under the repo root). The guide's table (`wiki/platform-setup.md`, Variables and
secrets) is the single list of names.

✏️ (writes a file of identifiers, not secrets, in the private folder; mode `600`). `RELEASE_APP_ID` is a placeholder until 9.3.

The file has three groups: the repository variables (`GCP_PROJECT_ID` to `RELEASE_APP_ID`), the environment variables (the same provider, a different deployer each: the `ENV_*` lines), and a script input that is never sent as a variable (`REVIEWER_USER_ID`, the production reviewer, you).

```bash
source ~/gke-setup.env
WIF="projects/${PROJECT_NUMBER}/locations/global/workloadIdentityPools/github/providers/github-oidc"
cat > ~/platform-config/github-vars.env <<EOF
GCP_PROJECT_ID=${PROJECT_ID}
GKE_CLUSTER=${CLUSTER}
GKE_LOCATION=${ZONE}
SERVICE_NAME=${SERVICE_NAME}
RELEASE_APP_ID=<APP_ID>
ENV_dev_GCP_WIF_PROVIDER=${WIF}
ENV_qa_GCP_WIF_PROVIDER=${WIF}
ENV_production_GCP_WIF_PROVIDER=${WIF}
ENV_dev_GCP_DEPLOYER_SA=gh-deployer-dev@${PROJECT_ID}.iam.gserviceaccount.com
ENV_qa_GCP_DEPLOYER_SA=gh-deployer-qa@${PROJECT_ID}.iam.gserviceaccount.com
ENV_production_GCP_DEPLOYER_SA=gh-deployer-production@${PROJECT_ID}.iam.gserviceaccount.com
REVIEWER_USER_ID=${GH_OWNER_ID}
EOF
chmod 600 ~/platform-config/github-vars.env
cat ~/platform-config/github-vars.env
```

Expect: the file printed with your values; replace `<APP_ID>` with the number once you have the App (9.3).
`DEPLOY_ENABLED` is left unset on purpose: deploys stay off until the platform rollout. Variables only
carry names and IDs, never a secret. `REVIEWER_USER_ID` is no longer used here: the environments' reviewers are code
in `github/`. The line stays in the example, and 9.4 skips it.

### 9.2 What is set now

🔍 Read-only: the repository variables, then the variables of each deploy environment.

```bash
gh variable list -R "${GH_REPO}"
for e in dev qa production; do printf '== %s\n' "${e}"; gh variable list --env "${e}" -R "${GH_REPO}"; done
```

### 9.3 Create the release GitHub App, and install it on the repository

By hand in the browser. Open **Settings → Developer settings → GitHub Apps → New GitHub App** and set:
repository permissions Contents (read and write), Pull requests (read and write), Issues (read and write),
Metadata (read), nothing else; webhooks off; a name of your choice. Save it. Put the **App ID** (shown on the
App's page) into `RELEASE_APP_ID` in the vars-file.

Then **install it on this repository only**: on the App's page choose **Install App**, pick your account and
select only this repository. Do this **before** the next `make github-apply`: the `release-tags` ruleset names the App as its one
actor (code in `github/`, taking the ID from the `RELEASE_APP_ID` variable), and GitHub refuses the ruleset with
`HTTP 422 Actor ... integration must be part of the ruleset source or owner organization` while the App is not
installed. The fix is to install the App and rerun `make github-apply`; it updates in place, so the rerun is safe.

**The shared workflows (`pipelines`) use the same App.** The owner does this once, in this order:

1. The App's page, **Install App**, the organization, **Configure**: add `pipelines` to the selected repositories.
2. `make github-apply`. *Expected:* `4 to add, 1 to change, 0 to destroy`, all in `pipelines`. It creates the `release` environment, requires the CI checks on `main`, and adds two rules for `v*` tags: only the
   App creates one, and nobody moves or deletes one, the App included.
3. In `pipelines`, **Settings, Environments, release, Add environment secret**: `RELEASE_APP_PRIVATE_KEY`, a private key of the App:
   the whole `.pem` file, with its `BEGIN` and `END` lines. A new one: the App's page, **Credentials, Key pairs, New key**. Leave the other
   keys there, `fullstack_template` uses one. Not **New repository secret**: every workflow could read that. Then save the key in the
   password manager and delete the file.
4. In `pipelines`, **Settings, Secrets and variables, Actions, Variables, New repository variable**: `RELEASE_APP_ID`, the App ID (a number,
   not the Client ID), the same value as in `fullstack_template`. It must be a **repository** variable: the workflow reads it before the job
   enters the environment, so a variable of the environment counts as missing, and the run is green without a release.
   Until this variable is there, the release workflow skips itself with a notice.
5. In `pipelines`, **Settings, General, Releases**: turn on **release immutability**. OpenTofu's GitHub provider (6.13.0) has no setting for it.

To remove one variable or secret of an environment, use the bin beside it. **Deleting the environment deletes its secrets and its branch rule
too.** To get it back: `make github-apply` (`2 to add`: the environment and its `main` rule), then add the secret again.

### 9.4 Set the variables

✏️ Sets each variable of the vars-file, repository and environment ones, with `gh variable set`.

```bash
F=~/platform-config/github-vars.env
while IFS='=' read -r k v; do
  case "$k" in
    ''|\#*|REVIEWER_USER_ID) continue ;;
    ENV_*) e="${k#ENV_}"; gh variable set "${e#*_}" --env "${e%%_*}" --body "$v" -R "${GH_REPO}" ;;
    *) gh variable set "$k" --body "$v" -R "${GH_REPO}" ;;
  esac
done < "$F"
```

Expect one `✓ Created/Updated variable …` line per name. Then the settings check's `variables` line is `OK`.
Re-run 9.2 to see them.

### 9.5 The App's private key 🔐

Generate it on the App's page, in the **Private keys** section (**Credentials → Key pairs**; that location
wording is added for completeness, not from the session): choose
**Generate a private key**. The browser downloads a `.pem` file. The script never sets secrets; store it
yourself, reading from the file so it never appears on screen, and then delete the local copy (a new key can be
generated any time).

✏️ 🔐 The `rm` runs only if the upload succeeded (`&&`), so a failed upload keeps the key and you can retry.

```bash
ls ~/Downloads/*.pem
KEY_FILE="${HOME}/Downloads/paste-the-file-name.private-key.pem"
gh secret set RELEASE_APP_PRIVATE_KEY --env release --repo "${GH_REPO}" < "${KEY_FILE}" \
  && rm -f "${KEY_FILE}"
gh secret list --env release --repo "${GH_REPO}"
```

Expect: the `ls` shows exactly the file you mean (the real file ended in `.private-key.pem`); the secret list
then shows `RELEASE_APP_PRIVATE_KEY` with an update time. If `gh secret set` fails, the file is still there:
fix the cause below and run it again. **Pitfalls hit here:**

- `<the-file>` is a placeholder. Typing it literally, or leaving it, gives "No such file". Replace it with the
  real name printed by `ls`.
- `ls` says "No such file" (the key was never generated, or was saved elsewhere). Search with
  `ls ~/Downloads/*.pem` and look in the browser's download list. Generate a key if there is none.
- A shell glob in a redirect (`< ~/Downloads/name.*.pem`): in bash it fails when it matches nothing or more than
  one file ("ambiguous redirect"); in zsh (with `MULTIOS`, the default) a glob that matches two files
  concatenates both into the input, so you could upload two keys joined together. Use the full exact name.
- `gh secret set` reports "Not Found" when `GH_REPO` does not name the real repository (a hyphen versus an
  underscore). `printf '%s\n' "${GH_REPO}"` first; the owner's env file had the template default, and the
  repository name had to be corrected there (and the command given the explicit repository once).
### 9.6 The first check from GitHub: `deploy-ops` `check`

The `check` operation logs in through WIF, gets the cluster credentials through the DNS endpoint, runs
`kubectl version` and `kubectl auth can-i --list` in the namespace. It is read-only. It runs only for a
workflow file that is on the default branch.

✏️ (starts a workflow run; changes nothing in the cluster)

```bash
for e in dev qa; do
  gh workflow run deploy-ops.yml --repo "${GH_REPO}" --ref main -f environment="${e}" -f operation=check
done
sleep 5; gh run list --repo "${GH_REPO}" --workflow deploy-ops.yml --limit 2
```

🔍 Follow the latest run, or open a finished one.

```bash
gh run watch --repo "${GH_REPO}" "$(gh run list --repo "${GH_REPO}" --workflow deploy-ops.yml --limit 1 --json databaseId --jq '.[0].databaseId')"
RUN_ID="paste-a-run-id-here"
gh run view "${RUN_ID}" --repo "${GH_REPO}"
```

Expect: green runs whose log shows a server version and a short `can-i --list` for the namespace (the
deployer's Helm verbs). `production` runs only from a `v*` tag (its branch policy refuses `main`), so its
first check waits for the first tag. If a run fails with `getAccessToken denied`, see 14: three separate
causes, all met here (the immutable subject, the zsh-mangled member and the propagation wait), and the fix
in 6.7. Never set `DEPLOY_ENABLED=true` before a successful check of that environment.


---

### 9.7 The security switches that code does not set

`github/` and the "lodestar baseline" do not set these. The owner switches them on once for each new **public** repository, on GitHub under **Settings**, **Advanced Security**:

1. **CodeQL analysis:** **Set up**, **Default**, keep the suggested languages, **Enable CodeQL**. *Expected:* `Repository settings saved`, then a run `CodeQL Setup` under **Actions**. It scans every
   pull request, every push to `main`, and weekly. It blocks a merge only where `github/repositories.tf` says `code_scanning = true` (below). The template is the exception: it runs CodeQL in its own CI, so leave the default setup off there.
2. **Malware alerts:** **On**. The switch shows only after **Dependabot alerts** is on, and GitHub's API does not list it, so look at it here.

A repository outside the organization does not get the "lodestar baseline". There, also switch on **Private vulnerability reporting**, **Dependency graph** (without it the shared dependency review
fails), **Dependabot alerts** and **Dependabot security updates**.

Leave off: **Automatic dependency submission** (for Java and .NET builds), the **AI scans** and **Agentic autofix** (they use paid credits).

A private repository has no CodeQL and no dependency review on the free plan.

Check it (owner or anyone with `gh`; it only reads):

```bash
gh api repos/lodestar-platform/infra/code-scanning/default-setup --jq .state
gh api "repos/lodestar-platform/infra/code-scanning/alerts?state=open" --jq '.[] | "\(.rule.id) \(.most_recent_instance.location.path)"'
```

*Expected:* `configured`, then one line for each open finding, or nothing. Read each finding in the code. Fix a real one; close a false one on GitHub with **Dismiss alert**, a reason and a sentence.

**Let CodeQL block a merge:** `code_scanning = true` in the rules of the repository's `main` ruleset (`github/repositories.tf`), then `make github-apply`. A **new** finding of high severity or worse, or
a new quality finding of the level `error`, then blocks the merge. Findings that are on `main` already do not. Set it only where CodeQL is `configured`: without a result the merge waits for ever.
After the apply, prove it with two pull requests that are closed unmerged: one that changes only text must become mergeable, one with a planted fault must be blocked.
*Seen on `.github`, 2026-12-28:* the text change had `CodeQL` green and was free to merge; the planted fault (a Flask server in debug mode) had every check green except `CodeQL`, and GitHub showed the merge as blocked.
The rule is on for `pipelines`, `charts` (from its apply, 9.9), `infra`, `.github` and the Pages site. The template needs none: `CI OK` holds its findings. Read the rule (any of these names fits in the address):

```bash
gh api repos/lodestar-platform/.github/rules/branches/main --jq '.[] | select(.type == "code_scanning") | .parameters.code_scanning_tools[] | "\(.tool) \(.security_alerts_threshold) \(.alerts_threshold)"'
```

*Expected:* `CodeQL high_or_higher errors`. *Way back:* remove the line and apply again.

**A repository outside this configuration** (in your own account) gets the same rule by hand: **Settings**, **Rules**, **Rulesets**, the ruleset for `main`, tick **Require code scanning results**, **Add tool**, `CodeQL`,
**Security alerts**: *High or higher*, **Alerts**: *Errors*, **Save changes**. Read it back with the command above and the repository's own address. *Way back:* clear the tick and save.

### 9.8 Labels of pull requests

Eleven labels say where a pull request comes from (`from: ...`), what kind of change it is (`kind: ...`) and whether it breaks something (`breaking`). They are `local.labels` in `github/repositories.tf`, set on every public
repository there (`pipelines`, `charts`, `infra`, `fullstack_template`, `.github`, the Pages site), not on `deploy`. The shared workflow `reusable-labels.yml` of `pipelines` puts them on pull requests and never creates one
(`pipelines`, `docs/README.md`, "Labels of a pull request"). Other labels are left alone.

**Apply** (owner): the token needs **Issues: Read and write** ([`github/README.md`](../../../github/README.md#applying-owner)). Test the exported token first. The request is empty on purpose, so it creates nothing, and it prints only a number:

```bash
printf 'header = "Authorization: Bearer %s"\n' "${GITHUB_TOKEN}" | curl -sS -K - -o /dev/null -w '%{http_code}\n' -X POST -d '{}' https://api.github.com/repos/lodestar-platform/pipelines/labels
```

`422` means that the token may write labels. `403`: Issues is missing or read-only. `401`: the value is wrong, expired or empty.

Then run `make github-apply` as above. *Expected*, for the first apply with nothing else waiting:
`Plan: 0 to import, 55 to add, 0 to change, 0 to destroy, 0 to replace`, and `55 to add` is one `create` line per label and repository. Read them back, per repository:

```bash
gh label list --repo lodestar-platform/<repo> --search from:
```

*Expected:* four lines, `from: person`, `from: renovate`, `from: dependabot` and `from: release`.

**A label that exists already** under the same name stops the apply with `422 Validation Failed ... already_exists` (the labels that were created stay, and a rerun plans only the rest). Import it: write an untracked
`github/labels-import.tf` with one block per such label, run `make github-apply` (the plan now imports it and updates its colour and description), then delete the file.

```hcl
import {
  to = module.repository["<repo>"].github_issue_label.this["from: person"]
  id = "<repo>:from: person"
}
```

**Way back:** take `labels = local.labels` out of a repository (or a line out of `local.labels`), then `scripts/github-apply.sh --allow-destroy` (see "A planned destroy" above). A deleted label disappears from every issue and pull request that had it.

**A repository outside this configuration** (in your own account): the same labels by hand, in bash or zsh. `--force` updates a label that exists.

```bash
repo='<owner>/<repo>'
while IFS='|' read -r name color description; do
  gh label create "${name}" --color "${color}" --description "${description}" --force --repo "${repo}"
done <<'LABELS'
from: person|1d76db|Opened by a person
from: renovate|0e8a16|Opened by Renovate
from: dependabot|006b75|Opened by Dependabot
from: release|5319e7|A release pull request opened by a bot
kind: feature|a2eeef|A new feature (feat)
kind: fix|d73a4a|A bug fix (fix)
kind: docs|0075ca|Documentation only (docs)
kind: ci|fbca04|CI or build changes (ci, build)
kind: deps|c5def5|A dependency update (deps, deps-dev)
kind: other|ededed|Any other type of change
breaking|b60205|Breaks something for users (!)
LABELS
```

*Way back:* `gh label delete 'breaking' --repo '<owner>/<repo>'`, per label.

### 9.9 A new public repository: `charts`

OpenTofu does not create it here: you create it on GitHub, and the apply adopts it (`github/imports.tf` imports every repository of `github/repositories.tf`, so a plan fails for one that does not exist). Its settings are those of `pipelines`, except the release tags: `app-lib-v*`, `tenant-v*` and `secret-store-v*`. All commands are the owner's. Keep the order: a ruleset on a repository without checks would leave every pull request waiting.

**1. Create it**, before the pull request that adds it to `github/` is opened (its CI plan needs the repository). Leave the description empty, as in the code. A new repository keeps a branch after its merge, so switch that here: OpenTofu ignores merge settings on an existing repository.

```bash
gh repo create lodestar-platform/charts --public --add-readme
gh repo edit lodestar-platform/charts --delete-branch-on-merge
```

*Expected:* the repository's address, then a `Edited repository` line.

**2. The release App:** on the App's page, **Install App**, the organization, **Configure**: add `charts` to the selected repositories. Without it GitHub refuses the tag rules with `422` (9.3).

**3. First content on `main`**, while no rule exists yet (13.3 for a push of a local commit, or a pull request that you merge). It has workflows with jobs named `CI OK` and `PR title (Conventional Commits)`, both run on a pull request and green once: the apply requires exactly these names.

**4. CodeQL:** **Settings**, **Advanced Security**, **CodeQL analysis**, **Set up**, **Default**, **Enable CodeQL** (9.7). The `main` ruleset blocks a merge without a CodeQL result. *Expected:* this command prints `configured`.

```bash
gh api repos/lodestar-platform/charts/code-scanning/default-setup --jq .state
```

**5. Apply**, after the pull request here is merged, from an up-to-date `main`, with the token and the two state inputs as in [Apply and check the settings as code](#apply-and-check-the-settings-as-code):

```bash
make github-apply
```

*Expected*, with nothing else waiting: `Plan: 2 to import, 17 to add, 2 to change, 0 to destroy, 0 to replace`. The two imports are the repository and its Actions permissions (they are also the two changes: an allow-list and provider-only attributes; a change that GitHub does not need is not listed, so the number can be lower). The 17 to add are the three rulesets (`main`, `release-tags`, `release-tags-final`), the `release` environment and its `main` rule, the variable `SETTINGS_AS_CODE` and 11 labels, all in `charts`. A label that exists already: 9.8.

**6. By hand, after the apply.** In `charts`:

- **Settings, Environments, release, Add environment secret:** `RELEASE_APP_PRIVATE_KEY`, a private key of the release App (as for `pipelines`, 9.3). Not a repository secret.
- **Settings, Secrets and variables, Actions, Variables:** the repository variable `RELEASE_APP_ID`, the App ID.
- **Settings, General, Releases:** turn on **release immutability**.
- **Settings, Advanced Security:** **Malware alerts** on (9.7).
- Give the Renovate App access to `charts`, where it has selected repositories only.

**7. Read the tag rules back** (it only reads):

```bash
for id in $(gh api repos/lodestar-platform/charts/rulesets --jq '.[] | select(.target == "tag") | .id'); do
  gh api "repos/lodestar-platform/charts/rulesets/${id}" --jq '"\(.name): \(.conditions.ref_name.include | join(" "))"'
done
```

*Expected:* two lines, `release-tags` and `release-tags-final`, each with `refs/tags/app-lib-v*`, `refs/tags/tenant-v*` and `refs/tags/secret-store-v*`. Then `scripts/github-settings-check.sh` (above): no `FAIL` that names `charts`.

A tag outside these three patterns is not protected: the release of `charts` must refuse it.

## 10. Read-only live-config export

Run from: anywhere, env file sourced. Goal: a private snapshot of the hand-built setup, the input for writing
and checking the OpenTofu code. Every command only reads; the files hold IDs, so the folder is private.

🔍 ✏️ (writes files in `~/platform-config/live`, mode `600`)

```bash
source ~/gke-setup.env
D="${HOME}/platform-config/live"; mkdir -p "${D}" && chmod 700 "${D}"

gcloud container clusters describe "${CLUSTER}" --location="${ZONE}" --format=yaml > "${D}/cluster.yaml"
gcloud container node-pools describe default-pool --cluster="${CLUSTER}" --location="${ZONE}" --format=yaml > "${D}/node-pool.yaml"
gcloud compute networks describe "${NETWORK}" --format=yaml > "${D}/network.yaml"
gcloud compute networks subnets describe "${SUBNET}" --region="${REGION}" --format=yaml > "${D}/subnet.yaml"
gcloud compute routers describe apps-router --region="${REGION}" --format=yaml > "${D}/router.yaml"
gcloud iam workload-identity-pools providers describe github-oidc --location=global \
  --workload-identity-pool=github --format=yaml > "${D}/wif-provider.yaml"
gcloud secrets describe "${SERVICE_NAME}-dev-db-user" --format=yaml > "${D}/secret-sample.yaml"

BILLING_ACCOUNT="$(gcloud billing projects describe "${PROJECT_ID}" --format='value(billingAccountName)' | cut -d/ -f2)"
gcloud billing budgets list --billing-account="${BILLING_ACCOUNT}" --format=yaml > "${D}/budget.yaml"

chmod 600 "${D}"/*.yaml && ls -l "${D}"
```

Expect: eight files, each `-rw-------`. The secret export is metadata only (name, replication, labels), never a
value. Run the whole block: a paste that leaves out the first lines leaves `D` undefined, and the
`> "${D}/..."` redirects then fail. The budget file is also where section 11 reads the budget's ID.


---
