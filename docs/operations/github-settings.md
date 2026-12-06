# Operations: GitHub settings and Git publishing

Part of the [operations runbook](README.md). Section numbers are the runbook's original ones, so references such as "section 5.1" keep working; the index maps each to its file.


## 9. GitHub repository settings and the release App

The organization's GitHub settings (repository settings, rulesets, environments, the Actions policy) are code in
`github/`: see [`github/README.md`](../../github/README.md). The owner applies them locally (`make github-init`
once, then `make github-apply`). CI plans them and runs `scripts/github-settings-check.sh` through the read-only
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

## 13. Git and publishing

Run from: this repository's root. Goal: push reviewed work, with the right author address, and turn on the
repository protection.

### 13.1 Before a push

🔍 The quality gates and the secret scan (nothing here applies anything).

```bash
make check
make secrets
git status --short
git log --oneline origin/main..HEAD
```

Expect: `make check` ends without an error (fmt, validate, tflint, checkov, `tofu test`, bats, shellcheck,
gitleaks, actionlint, zizmor); `make secrets` runs gitleaks over the history and reports `no leaks found`.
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
then require them. The `main` ruleset and the other settings are applied from `github/` (section 9).

**Conventional Commits** is the commit and PR-title format `type(scope): summary` (`feat`, `fix`, `docs`,
`chore`, ...; a `!` marks a breaking change). The squash merge takes the PR *title* as the commit message on
`main`, and the PR-title check holds it to the format, so the history stays machine-readable.
