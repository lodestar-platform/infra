# Operate

## Manual actions

Everything you do by hand around the workflows, in one place. Run from this repository's root. `gh` must not see the
template's `GH_REPO`, so each block unsets it and passes `-R`. Log in first (`gh auth login`, [workstation.md](setup/workstation.md#13-github-cli-and-login)).

### After the OpenTofu names change

The names change renames resources inside the OpenTofu code (`moved` blocks), renames some variables (the old names keep
working until 2027-01-15) and adds one output, `github_variables`, next to the old UPPER_SNAKE outputs. Every plan after
it shows moves and output changes only: `0 to add, 0 to change, 0 to destroy`. Anything else (a create, an update, a
destroy, a replace) is a stop: do not apply, and paste the plan.

| Root | Who applies | What the plan shows |
| --- | --- | --- |
| `envs/apps` and `envs/prod` | CI, after your approval of the `apply.yml` run | `has moved to` lines, and `Changes to Outputs` for `github_variables` and the changed output descriptions |
| `bootstrap` and `bootstrap/prod` | you, locally | `has moved to` lines only |
| `github` | you, with `make github-apply` | eight moves: the organization's two Actions permissions, and the Actions variable of each of the six repositories of that time (`github_actions_variable.settings_as_code` → `.this`); nothing to add, change or destroy |

✏️ Local saved plans. Nothing is applied until the `tofu apply` line.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
git switch main
git pull --ff-only
tofu -chdir=bootstrap init -input=false
tofu -chdir=bootstrap plan -input=false -out=names.tfplan
tofu -chdir=bootstrap show -no-color names.tfplan | grep -E 'has moved to|will be (created|updated|destroyed|replaced)'
```

Expected: only `has moved to` lines, no `will be` line. Then apply the same file, and prove it:

```bash
tofu -chdir=bootstrap apply names.tfplan
rm -f bootstrap/names.tfplan
tofu -chdir=bootstrap plan -input=false
```

Expected: `No changes.` `-input=false` makes a missing variable an error instead of a question, which a pipe (`| tail`)
would hide. Then check whether `bootstrap/prod` was ever applied:

```bash
tofu -chdir=bootstrap/prod init -input=false
tofu -chdir=bootstrap/prod state list 2>/dev/null | wc -l
```

Expected: a count. `0` means production was never bootstrapped: skip it (its first apply starts with the new names).
Otherwise repeat both blocks for `bootstrap/prod` (replace `bootstrap` with `bootstrap/prod`). The owner's
`terraform.tfvars` keeps working: `ci_github_owner_id` and `enable_applier` are read until 2027-01-15; rename them to
`github_owner_id` and `applier_enabled` before then.

For `github`, run `make github-apply` as in [github-settings-and-export.md](setup/github-settings-and-export.md#apply-and-check-the-settings-as-code):
the summary ends its count line with `, 8 to move` and lists the eight `move <from> -> <to>` lines of the table above, and nothing to add, change or destroy; type `apply`. Until then the weekly drift run reports these moves as "Drift detected in github"; the next clean run after the apply closes the issue.

For `envs/apps` and `envs/prod`, CI applies after your approval. Since #75 a plan of moves and outputs is a plan with
changes (before it, the runs skipped both applies: see the troubleshooting index). Open the waiting `apply.yml` run:
its summary lists the moves and the output change. Approve only when it matches the table. `envs/apps` was applied this
way on 2026-12-14 (7 moves and the `github_variables` output). `envs/prod` plans nothing while its CI identity is not
configured (production is not built), so its jobs skip. After the apply, read the new output with the loop of the
production runbook (step 9): `tofu -chdir=envs/prod output -json github_variables | jq .`.

### Start a workflow by hand

`plan.yml`, `ci.yml`, `drift.yml` and `apply.yml` take `workflow_dispatch`. The first three only read; `apply.yml` has its
own section ([3](deploy/ci-apply-flow.md#3-dry-runs-and-the-allow-inputs)).

✏️ Starts a run on `main`. Plan and drift read the cloud with the read-only identity; nothing is changed.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh workflow run plan.yml -R lodestar-platform/infra --ref main
gh workflow run ci.yml -R lodestar-platform/infra --ref main
gh workflow run drift.yml -R lodestar-platform/infra --ref main
```

Expected: nothing is printed for each; the run appears in the list within a few seconds. `drift.yml` jobs only run on
`main`; a run on another ref skips them.

### Allow a new action

The organization runs only the actions on its allow-list, so a workflow with a missing one fails. The list
stands in two places, and a workflow needs both: `patterns_allowed` in [`github/org.tf`](../../github/org.tf) for the organization, and
`action_patterns` in [`github/repositories.tf`](../../github/repositories.tf), one list that all repositories share. The form is `owner/repo@*`; an
action in a folder has a line of its own, such as `actions/cache/restore@*`. Add the
line to both in a pull request, then apply `github/` with
[`make github-apply`](setup/github-settings-and-export.md#apply-and-check-the-settings-as-code) before a workflow that
uses the action runs.

### Follow a run

🔍

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh run list -R lodestar-platform/infra --workflow plan.yml --limit 5
RUN_ID="<run-id-from-the-list>"
gh run watch "${RUN_ID}" -R lodestar-platform/infra --exit-status
```

Expected: the list shows status and conclusion; `watch` follows the jobs and ends with the run's result, and a
non-zero exit if it failed. The summary of a run is on its page: `gh run view "${RUN_ID}" -R lodestar-platform/infra --web`.

GitHub limits how many jobs run at a time across all repositories of the organization, so an `apply.yml` run can wait for
a runner while a service's CI runs.

### Approve an environment deployment

The `Apply` run waits on the environment `apply-apps` or `apply-prod` (production adds a 5-minute wait
after approval). The only reviewer is the owner, set in `github/repositories.tf` (an owner-only decision); the
deployment is limited to `main`. Approve in the browser or from the terminal: [section 2](deploy/ci-apply-flow.md#2-approving-a-run-and-reading-the-summary).

### Merge a PR when it is green

Only after the required checks pass and you have read the diff and the plan summary.

✏️ (owner, or the agent where the owner has allowed it)

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh pr checks "<pr-number>" -R lodestar-platform/infra --watch
gh pr view "<pr-number>" -R lodestar-platform/infra --json headRefOid --jq .headRefOid
gh pr merge "<pr-number>" -R lodestar-platform/infra --squash --match-head-commit "<sha-from-the-line-above>"
```

Expected: `watch` ends with every check passing; the second line prints the head commit; the merge succeeds only if the
branch still has that commit, so a push after your review makes it fail instead of merging unreviewed code. The squash
takes the PR title as the commit message. A merge that changes a root starts `apply.yml` (section 2); one that changes
`bootstrap/**` posts the reminder of [section 8](deploy/ci-apply-rollout.md#8-the-bootstrap-reminder).

### Triage a drift issue

Drift opens an issue and leaves the run green. **A red run is something else:** a plan that failed, or a `FAIL` line of the GitHub
settings check. Open the run, read the failed job, and look for its message in [troubleshooting.md](troubleshooting.md).

`drift.yml` opens one issue per root, titled `Drift detected in envs/apps`, `Drift detected in envs/prod` or
`Drift detected in github`, and closes it when a later run finds no drift. The workflow sets no label; find the issues
by title.

🔍

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh issue list -R lodestar-platform/infra --state open --search 'Drift detected in'
gh issue view "<issue-number>" -R lodestar-platform/infra
```

Expected: the issue holds the summary (addresses and actions, never values) and a link to the run. Open the run to read
its job summary. Then reproduce locally with a read-only plan, and read it. It needs
[what every command by hand needs](README.md#before-a-command-by-hand); for production use `envs/prod` in the production terminal:

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir=envs/apps init -input=false
tofu -chdir=envs/apps plan
```

Expected: the same addresses. If the change is real (someone edited the cloud by hand), either undo it in the cloud or put
it in the code and let CI apply ([section 1](deploy/ci-apply-flow.md#1-how-it-works)). If it is a false positive, fix the code that causes it.
The next clean run closes the issue by itself. For `github`, run the plan through [`make github-apply`](setup/github-settings-and-export.md#apply-and-check-the-settings-as-code)
and answer anything but `apply` to look only.

### Change a repository's merge setting

The merge settings are the keys of [`github/merge-settings.json`](../../github/merge-settings.json): the allowed merge
methods, `allow_update_branch`, `allow_auto_merge`, `delete_branch_on_merge`, and the commit title and message formats.
`make github-apply` does not change them on an existing repository. OpenTofu ignores them there, because a read-only
token's REST view returns null for them (the `lifecycle` block in `modules/github-repository/main.tf`). They apply only
when a repository is created.

So a change has two halves, in either order:

1. A PR that changes the value in `github/merge-settings.json`.
2. The live change, with `gh api` (owner: it needs admin on the repository).

`scripts/github-settings-check.sh` (check `merge-settings`) compares the two through GraphQL. A PR's plan shows the
result for information only; the weekly `drift.yml` run fails on a difference, so finish both halves within a week.

✏️ (owner). For example, delete a PR's branch automatically after it merges:

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
unset GH_REPO
gh api -X PATCH "repos/lodestar-platform/<repo>" -F delete_branch_on_merge=true
gh api "repos/lodestar-platform/<repo>" --jq .delete_branch_on_merge
```

Expected: the last line prints `true`. The REST API takes the same key names as `merge-settings.json`. For the Pages
repository, `<repo>` is the organization's `.github.io` repository (`<org>.github.io` in the file).

## 16. Appendix: pausing the cluster and other one-off commands

### 16.1 Pause and resume the cluster (cost control)

The owner paused and resumed the earlier cluster to save money. Turn the autoscaler off first, or it adds a
node back for the system Pods. While paused you pay only for disks (and a load balancer, if there is one), and
the Cloudflare Tunnel's connector is down too.

✏️ Pause.

```bash
source ~/gke-setup.env
gcloud container node-pools update default-pool --cluster="${CLUSTER}" --location="${ZONE}" --no-enable-autoscaling
gcloud container clusters resize "${CLUSTER}" --location="${ZONE}" --node-pool=default-pool --num-nodes=0 --quiet
```

✏️ Resume (two nodes, then the autoscaler back on with the limits of [the cluster page](setup/gke-cluster.md#52-create-the-cluster)).

```bash
source ~/gke-setup.env
gcloud container clusters resize "${CLUSTER}" --location="${ZONE}" --node-pool=default-pool --num-nodes=2 --quiet
gcloud container node-pools update default-pool --cluster="${CLUSTER}" --location="${ZONE}" \
  --enable-autoscaling --min-nodes=1 --max-nodes=3
```

Expect: a few minutes after the pause `kubectl get nodes` prints `No resources found`; after the resume, 2
nodes `Ready`. The node pool is now part of the OpenTofu cluster module: the next plan shows the missing
autoscaler as drift (not the node count, which it ignores). So while the cluster is paused, approve no run for
`apply-apps`: it would switch the autoscaler on again. Expect a drift issue on Monday; it closes after the resume.

### 16.2 Look up a domain's registrar

🔍 Read-only. Used while choosing a domain for the Cloudflare step. `${DOMAIN}` is your domain name.

```bash
curl -fsSL "https://rdap.org/domain/${DOMAIN}" | jq -r '.entities[]? | select(.roles | index("registrar")) | .vcardArray[1][] | select(.[0] == "fn") | .[3]'
```

Expect: the registrar's name.

## 13. Git and publishing

Run from: this repository's root. Goal: push reviewed work, with the right author address, and turn on the
repository protection.

### 13.1 Before a push

🔍 The quality gates and the secret scan (nothing here applies anything).

```bash
make check
make secrets-check
git status --short
git log --oneline origin/main..HEAD
```

Expect: `make check` ends without an error (fmt, validate, tflint, checkov, `tofu test`, bats, shellcheck,
gitleaks, actionlint, zizmor); `make secrets-check` runs gitleaks over the history and reports `no leaks found`.
Then scan the *added lines* for anything identifying (this repository and its docs are public). Added for
completeness, not from the session:

🔍

```bash
git diff origin/main..HEAD | grep -nE '^\+.*([0-9]{10,}|@gmail|@users\.noreply)' || printf 'nothing identifying found\n'
```

Expect: `nothing identifying found`. A hit is a stop: look at the line. Numbers of 10 or more digits are
project numbers and IDs; real e-mail addresses must not appear.

### 13.2 The GitHub noreply address

Every commit carries an author e-mail. If it is your real address, it becomes public in a public repository.
GitHub gives each account a **noreply address**, `<id>+<username>@users.noreply.github.com` (find the numeric
id with `gh api user --jq .id`; the address is also shown under **Settings → Emails**). With the setting
**Block command line pushes that expose my email** on, GitHub refuses a push whose commits use a private
address (`GH007`). Set the noreply address, per repository or globally:

✏️ For one repository (run inside it):

```bash
git config user.email "<id>+<username>@users.noreply.github.com"
```

✏️ For every repository on this machine:

```bash
git config --global user.email "<id>+<username>@users.noreply.github.com"
```

✏️ The owner copied the address already set in this repository to the other repositories he works in:

```bash
NR="$(git config user.email)"
for d in repo-one repo-two repo-three; do git -C ~/path/to/"${d}" config user.email "${NR}"; done
```

🔍 Check: `git config user.email` inside each repository, and `git log -1 --format='%ae'`. The setting only
affects *new* commits; rewriting old ones is a separate, history-changing step that needs the owner's explicit
approval.

### 13.3 The first push of a repository

For a first push of an existing local commit to an empty GitHub repository (no README or licence on GitHub, so
the push is plain):

✏️

```bash
COMMIT="paste-the-commit-sha-here"
git push origin "${COMMIT}:refs/heads/main"
```

Why the explicit refspec: it pushes exactly that commit, fast-forward only, with no force. Do this **before**
any ruleset exists: a `main` ruleset that requires a pull request would refuse the push. From then on, work
goes through pull requests.

### 13.4 CI first run, then protect `main`

Push a branch and open a pull request so that `CI OK` and `PR title (Conventional Commits)` run once; GitHub can
then require them. The `main` ruleset and the other settings are applied from `github/` ([GitHub settings](setup/github-settings-and-export.md)).

**Conventional Commits** is the commit and PR-title format `type(scope): summary` (`feat`, `fix`, `docs`,
`chore`, ...; a `!` marks a breaking change). The squash merge takes the PR *title* as the commit message on
`main`, and the PR-title check holds it to the format, so the history stays machine-readable.

## Moving a repository

The six repositories moved into the organization `lodestar-platform` on 6 December 2026. A rename changes nothing for
the CI logins: their members are keyed on the repository ID. A transfer to a new owner needs the owner-transfer
transition back for a while: it was removed by the commit `refactor(identity): remove the owner-transfer transition`
(`git log --grep='remove the owner-transfer transition'`). The full steps of the move, with what a service repository's
release App, Renovate and Pages site need, are in this page at commit `0a63fd9`:
`git show 0a63fd9:docs/operations/operate.md`.
