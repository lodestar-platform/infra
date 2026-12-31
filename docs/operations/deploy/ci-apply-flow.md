# CI applies: the flow

- **When:** a change under `envs/` is merged, or you run `apply.yml` by hand.
- **Before you start:** [the CI identities](../setup/ci-identity.md) and `gh` logged in.
- **How long:** not measured.
- **Who:** the owner approves; CI applies.

Part of the [operations runbook](../README.md). This page is the one runbook for the CI apply flow of `envs/apps` and
`envs/prod`: how a change reaches the cloud, and how you approve it. What to do when something fails is in
[debug.md](../debug.md#6-failures); how it was switched on, in [the rollout](ci-apply-rollout.md). Other pages link here instead of repeating it. The design, with its reasons, is
[`docs/designs/2026-11-28-ci-applies.md`](../../designs/2026-11-28-ci-applies.md); the applier's roles are in
[ci-applier-roles.md](../ci-applier-roles.md).

What stays by hand, always: the `bootstrap/` and `bootstrap/prod/` roots (they hold the state backend and every CI
identity), imports, undeletes and other one-off operations. The agent that wrote this code never applies anything;
CI applies a non-bootstrap root only after your approval in GitHub.

Conventions, as in the rest of the runbook: 🔍 read-only, ✏️ changes something, every block is followed by an
`Expect` line, and commands are written for zsh (braced variables, `printf`, no comments in blocks). Run them from
this repository's root. The `apps` terminal loads `~/gke-setup.env`, which sets `LODESTAR_REPO` (the CI identity
runbook, [step 1](../setup/ci-identity.md#1-this-repositorys-ids)); `gh` must not see the
template's `GH_REPO`, so every block that calls `gh` unsets it or passes `-R`. A production terminal loads
`~/prod-setup.env` instead (production runbook, step 0.3).

## 1. How it works

```text
merge to main (a change under envs/<root>/, modules/ or the scripts that plan)
manual run: gh workflow run apply.yml -f root=<root> -f mode=plan|apply [-f allow_*=true]
        |
        v
plan-<root>    as the read-only planner (tofu-planner), no approval needed
  tofu plan -out (the file is encrypted with the state key), redacted summary, policy guards
  no changes ................................................. stop: nothing to approve
  guard hit without its allow_* input ........................ stop: the job is red
  mode=plan, or APPLY_MODE=plan ........................... stop: summary only
  changes + guards pass + mode=apply + APPLY_MODE=apply .... upload the encrypted plan (2 days) and its SHA-256
        |
        v
apply-<root>   environment apply-<root>: waits for your approval (prod: then a 5-minute timer)
  superseded by a later commit to this root? ................. skip with a notice
  as the applier (tofu-applier), with the environment's secrets GCP_<ROOT>_APPLIER_WIF_PROVIDER and GCP_<ROOT>_APPLIER_SA:
  download, check the digest and the encryption, tofu apply <exactly that file>
  verify: tofu plan -detailed-exitcode must report No changes
  delete the artifact, comment on the merged PR, close (or open) the issue "Apply failed in envs/<root>"
```

- **What counts as a change:** a create, update, delete or replace, an import, a **move** (a `moved` block that renames
  an address in state) and an **output change** (a new, changed or removed output). A plan of moves and outputs only
  has changes: it is uploaded and waits for your approval, because until it is applied the moves stay pending in the
  state and a new output is not in it. Only a ruleset bypass list that the read-only App cannot see is ignored. The
  summary lists each move as `- <from> → <to>: move` and each changed output as `- output <name>: create|update|delete`
  (a name only, never a value), and the count line gains `N to move` and `N output changes`.
- **Drift:** the weekly `drift.yml` uses the same rule, so a pending move or output change opens "Drift detected in
  envs/<root>" until it is applied. Approve the waiting `apply.yml` run; the next drift run closes the issue.
- **Triggers:** a push to `main` (a squash merge) and `workflow_dispatch` only. Never a pull request: the planner's
  and the applier's Workload Identity conditions admit `apply.yml` only on `main`, and the applier only through its
  environment (its repository ID and its name).
- **Which roots plan:** `scripts/ci-changed.sh` decides, with `bootstrap/**` filtered out first. `envs/apps/` plans
  apps; `envs/prod/` plans prod; `modules/` (without `modules/github-repository/`) and the
  scripts that plan (listed in its header) plan both. A manual run plans the root you name. A
  change under `bootstrap/` or `bootstrap/prod/` plans no env root here (section 8); a pull request's `plan.yml` does
  plan prod for `bootstrap/prod/`.
- **Both roots in one merge:** `apply-prod` waits for `apply-apps`. It runs when apps applied, was skipped (no
  changes) or was superseded, and never after an apps failure.
- **Logs:** the public log gets counts only. The job summary, the PR comment and the issue hold counts, resource
  addresses, actions, role names and error headlines, all redacted; never an attribute value. The plan, its JSON and
  the apply output live in runner files that are deleted.
- **Timeouts:** 15 minutes to plan, 90 to apply (GKE changes are slow). The state lock waits up to 5 minutes.

## 2. Approving a run and reading the summary

A merge that changes a root ends its plan job with the summary and, on the merged PR, a comment
`### envs/<root>: plan, waiting for approval` with the same summary and a link to the run. GitHub also notifies you
that a deployment is waiting for review.

The summary of `Plan envs/<root>` reads, top to bottom:

- `### Plan for envs/<root>` and `Mode: apply; APPLY_MODE: apply.`;
- `Plan: N to add, M to change, K to destroy, R to replace.` (from the plan JSON; imports and forgets aren't counted
  in it, but they are listed);
- one line per changed resource, `- <address>: <actions>`, in a text block;
- any `allow_*` input used (`` - `allow_destroy` used ``), then the policy hits, one per line,
  `- <guard>: <address> (<actions>[, <role>])`;
- `Plan digest (SHA-256): <64 hex characters>`, the exact file the apply job will use.

Before you approve, check:

1. The addresses and actions are what the PR meant to change. Compare them with the PR's own plan (the `Plan`
   workflow on the PR): they can differ if another change merged in between, and then you need to know why.
2. No destroy and no replace you didn't expect. A destroy can't reach the approval step without `allow_destroy`,
   which only a manual run can set.
3. On production: the same, and you have time for the 5-minute wait timer that follows the approval.

✏️ Approve in the browser: the run's page, **Review deployments**, tick `apply-<root>`, then **Approve and
deploy** (or **Reject**). The same from the terminal: first the waiting environment's id.

```bash
unset GH_REPO
RUN_ID="$(gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --limit 1 --json databaseId --jq '.[0].databaseId')"
gh api "repos/${LODESTAR_REPO}/actions/runs/${RUN_ID}/pending_deployments" --jq '.[] | [.environment.id, .environment.name] | @tsv'
```

Expect: one line, a number and `apply-apps` (or `apply-prod`). No line: nothing is waiting in that run
(check `RUN_ID` is the run you mean, with `gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --limit 5`).

✏️ Approve it (use `state=rejected` to reject; the comment is required and is stored with the approval record):

```bash
ENV_ID="$(gh api "repos/${LODESTAR_REPO}/actions/runs/${RUN_ID}/pending_deployments" --jq '.[0].environment.id')"
gh api -X POST "repos/${LODESTAR_REPO}/actions/runs/${RUN_ID}/pending_deployments" -F "environment_ids[]=${ENV_ID}" -f state=approved -f comment="plan summary reviewed" --jq '.[].id'
gh run watch "${RUN_ID}" -R "${LODESTAR_REPO}"
```

Expect: a deployment id, then the run proceeds to `Apply envs/<root>` and ends green. Its summary says
`### Apply of envs/<root>`, `Apply: N added, M changed, K destroyed.` and `Verify: No changes.`; the merged PR gets
a comment `### envs/<root>: applied and verified`. Any other result: [failures](../debug.md#6-failures).

## 3. Dry runs and the allow inputs

A dry run plans and summarises and never applies, uploads or asks for approval. Use it before a risky merge, after a
break-glass apply, or to see what a root would do now.

🔍 Starts a run that only reads the cloud.

```bash
unset GH_REPO
gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=apps -f mode=plan
sleep 10
gh run watch "$(gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --limit 1 --json databaseId --jq '.[0].databaseId')" -R "${LODESTAR_REPO}"
```

Expect: the job `Plan envs/apps` succeeds and its summary starts `Mode: plan`; with nothing pending it reads
`Plan: 0 to add, 0 to change, 0 to destroy, 0 to replace.` and `No changes.`. No apply job starts. Use `root=prod` for
production.

**The guards** run in `apply.yml` only, not in a pull request's plan. They fail the plan job, before any approval, when the plan contains (`scripts/ci-plan-policy.sh`):

| Guard | Fires on | Passes only with |
| --- | --- | --- |
| `destroy` | any delete, including the delete half of a replace | `allow_destroy` |
| `deletion-protection` | `deletion_protection` going from true to false (or to unknown) | `allow_destroy` |
| `privileged-iam` | a grant of a role in `scripts/ci-privileged-roles.txt`, an unconditioned project-level `roles/secretmanager.secretAccessor`, and any change to the types IAM can't limit (service-account IAM and keys, billing-account IAM, audit config, IAM policies, custom roles, Principal Access Boundary) | `allow_privileged_iam` |
| `identity` | any change under `modules/gcp-github-wif` (the deployers and the drift readers), and any workload identity pool or provider anywhere | `allow_identity_change` |

A merge always runs with the three inputs false, so a merge whose plan hits a guard ends red with
`the plan hits a policy guard that no allow_* input allows; see the summary`, and nothing waits for approval. The
merged PR gets `### envs/<root>: blocked by a policy guard, nothing to approve` with the hit lines and
`Read each hit, then dispatch with the matching allow_* input to proceed`. Read the summary's hit lines. If the change is intended, run the plan again by hand with the matching input and
`mode=apply`; it then waits for your approval like a merge:

✏️ (after approval, this applies; the inputs only let the plan reach the approval step)

```bash
unset GH_REPO
gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=apps -f mode=apply -f allow_identity_change=true
```

Expect: a new run whose summary lists `` - `allow_identity_change` used `` above the hits, then the approval request
of section 2. An input lets every hit of its guard through, so pass only the ones the hits need. Removing a drift reader, for example, is a destroy of an identity and
of its service-account IAM, so it needs `allow_destroy=true`, `allow_identity_change=true` and
`allow_privileged_iam=true`.

## 4. The three APPLY_MODE states

`APPLY_MODE` is a repository variable. It switches the whole workflow, for both roots:

| Value | What a merge or a manual run does |
| --- | --- |
| unset, `off` or any other value | only the job `Apply disabled` runs, with the notice `apply.yml is off: set the repository variable APPLY_MODE to plan or apply (docs/operations/deploy/ci-apply-flow.md#4-the-three-apply_mode-states)` |
| `plan` | the plan jobs plan, check and summarise; nothing is uploaded and no apply job runs, even with `mode=apply` |
| `apply` | the full flow of section 1 |

✏️ Set it (`plan` or `apply`), or remove it:

```bash
unset GH_REPO
gh variable set APPLY_MODE --body plan -R "${LODESTAR_REPO}"
gh variable list -R "${LODESTAR_REPO}" | cut -f1,2 | grep '^APPLY_MODE'
```

Expect: `Created variable APPLY_MODE` (or `Updated`), then `APPLY_MODE` and `plan`. To stop CI applies while
keeping dry runs, for example while you apply by hand (README, "Break-glass"), set it to `plan` as above: merges then
only plan. Deleting it (`gh variable delete APPLY_MODE -R "${LODESTAR_REPO}"`) stops dry runs too. A run that is
already waiting for approval keeps waiting: reject it as well.

## 5. Superseded and stale runs

There are no concurrency groups: every merge gets its own run, and several can wait for approval at once. What keeps
them safe:

- **Superseded:** after you approve, and before it downloads anything, the apply job checks whether a later commit
  on `main` would plan the same root. If one did, it skips with
  `superseded by <short sha>, a later change to envs/<root>; its run plans this root (check that run's status)`:
  that later run's plan contains this change too. The PR comment says
  `### envs/<root>: superseded by a later change to this root`. The check runs the approved commit's own scripts:
  the job detaches to that commit first (and fails if `HEAD` isn't it), then compares it with `origin/main`.
- **The state lock** serialises two applies of the same root (the second waits up to 5 minutes).
- **A stale plan is refused:** if the state changed after the plan was made (another apply, a break-glass apply),
  OpenTofu refuses the saved plan and nothing is applied. The job fails (exit code 5) with
  `stale: re-run the workflow (the state changed after the plan; nothing was applied)`.

What you do:

- **Several runs waiting for the same root:** approve the newest and reject the older ones. Approving an older one
  is harmless (it skips as superseded), but rejecting keeps the record clear.
- **A run that waited long:** reject it if anything was applied to that root since its plan, or if you are unsure,
  and start a new run (`mode=apply`, section 3). A waiting run doesn't block others, but its plan goes stale, and
  after 2 days its artifact is gone ([a missing artifact](../debug.md#64-a-missing-artifact)).
- **Apps superseded, prod waiting in the same run:** `apply-prod` still runs after approval, with the notice
  `apps was superseded by <short sha>; approve prod after that run has applied apps`. Approve prod only once the
  newer run has applied apps: a shared module change must reach apps first. If in doubt, reject prod; the newer run
  plans prod too when the change touched it.
- **A stale plan:** start a new run for that root (`gh workflow run apply.yml -R "${LODESTAR_REPO}" -f root=<root> -f mode=apply`),
  review its plan and approve it.
