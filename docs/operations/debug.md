# Debug

## 6. Failures

A failed apply leaves a consistent but partial state: OpenTofu records each resource as it goes. The verify plan
shows what is left. Fix forward with a PR (it goes through the same flow), or start a new run. A rollback is a
revert PR, through the same flow too.

### 6.1 The ci-apply exit codes

`scripts/ci-apply.sh` runs in the step `Init, apply and verify (summary only)`; its exit code is the step's.

| Code | Meaning | What to do |
| --- | --- | --- |
| 0 | applied, and the verify plan reported `No changes` | nothing |
| 1 | a usage error, or invalid JSON in a masked input (`GCP_PROD_SERVICES`) | a workflow or secret problem: fix it, then start a new run |
| 4 | nothing ran: no plan (`no plan: re-run the workflow`), a symlinked plan, a malformed or wrong digest, or a plan that isn't encrypted; `tofu` never started | start a new run; a wrong digest or an unencrypted plan twice in a row is a security event: stop and investigate |
| 5 | the apply or the verify plan failed, including a stale plan (`stale: re-run the workflow ...`) and a failed `tofu init` | read the error headlines in the summary; for stale, start a new run; otherwise fix forward |
| 6 | the apply finished, but the verify plan shows changes (`apply left changes`) | the summary lists the addresses still changing; a dry run (section 3) shows them again; fix the code (a perpetual diff) or start a new run |

Only the headline of each error reaches the summary (the text before its first `: `, redacted). For the full
message, reproduce it with a local plan (README, "Break-glass"), never by printing the log in CI.

### 6.2 The "Apply failed in envs/<root>" issue

A failed apply (codes 1, 4, 5 or 6) opens one issue `Apply failed in envs/<root>`, or updates it if it is already open.
Its body is the redacted summary and the run's link. The next run that applies and verifies that root closes it
with `Applied and verified in the latest run: <run url>`. A run that didn't reach the apply (rejected, superseded,
not configured, or a failed download or setup) opens no issue; the PR comment says which. Don't close the issue by
hand while the root is still failing: it is the record that the cloud and `main` differ.

### 6.3 A re-run after a successful apply

Re-running the apply job of a run that already applied does nothing harmful: the artifact was deleted after the
apply, so `Download the encrypted plan` fails, nothing is applied, and the PR comment says
`the apply did not run (configuration, download or setup failed)`. Re-running all jobs of an old run plans that old
commit again and asks for approval again; its apply skips as superseded if a later commit on `main` plans the same root. Neither is needed:
to apply something, merge it or start a new run (section 3).

### 6.4 A missing artifact

The encrypted plan is kept for 2 days. An approval after that, or a re-run as above, fails at
`Download the encrypted plan` with nothing applied. Start a new run with `mode=apply`: a plan that old is likely
stale anyway. If the apply job says `not configured: ... (GCP_<ROOT>_APPLIER_* are secrets of the environment apply-<root>)`,
the environment secrets are missing: set them (rollout step 2d, or 5 for prod), then start a new run.

## 7. Force-unlock (break-glass)

A job that timed out or was cancelled mid-apply can leave the state lock held. Every later apply of that root, and
every plan on your computer, then fails with `Error acquiring the state lock`; CI's plans take no lock and go on. Unlock it by hand, and only when no run is applying.

You need [what every command by hand needs](README.md#before-a-command-by-hand). For production, source `~/prod-setup.env`
instead of `~/gke-setup.env`, and write `envs/prod`.

🔍 No apply run is in progress:

```bash
source ~/gke-setup.env
unset GH_REPO
gh run list --workflow apply.yml -R "${LODESTAR_REPO}" --status in_progress
```

Expect: no runs listed. If one is listed, wait for it or cancel it first. Approve no waiting run until the lock is free. The
steps of [break-glass](../../README.md#break-glass) are for an apply by hand; an unlock doesn't need them.

🔍 Read the lock id. The CI log never shows it (only error headlines are published), so take it from a local plan
with your own login:

```bash
export PATH="${PWD}/.tools/bin:${PATH}"
tofu -chdir=envs/apps init
tofu -chdir=envs/apps plan
```

Expect: `Error: Error acquiring the state lock`, then a `Lock Info:` block: its `ID:` line is the lock id,
`Operation:` is `OperationTypeApply` (the apply was interrupted) or `OperationTypePlan` (the verify plan was), and
`Who:` names a GitHub runner. A plan that runs instead means the lock is
already free: stop here.

✏️ Release it (it asks for `yes`):

```bash
LOCK_ID="paste-the-ID-line-value-here"
tofu -chdir=envs/apps force-unlock "${LOCK_ID}"
```

Expect: `OpenTofu state has been successfully unlocked!`. Then run a dry run (section 3) to see what the interrupted
apply left, and fix forward. For production use `envs/prod` from the production terminal. Never unlock a lock whose
`Who:` is not a runner unless you know that apply is dead.
