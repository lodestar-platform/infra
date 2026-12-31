# Teardown

Part of the [operations runbook](README.md). How to take the platform down, root by root.

**Owner only. Never through CI.** Every step here is marked "(owner)". CI never destroys: `apply.yml` refuses a plan
with a destroy unless a manual run sets `allow_destroy`, and the `bootstrap/`, `bootstrap/prod/` and `github/` roots are
never applied from CI at all. Do not use the `allow_*` inputs for a teardown; run it from your own terminal, with
saved plans you have read.

Conventions as in the rest of the runbook: 🔍 read-only, ✏️ changes something, an *Expected:* line after each step,
`printf` and braced variables for zsh. Placeholders in angle brackets (`<project-id>`, `<state-bucket>`, `<key-ring>`,
`<key>`, `<org>`) are yours to fill. Run from this repository's root unless a block says otherwise:
`cd ~/Documents/projects/k8s/repo/lodestar-infra`.

## 0. Before you start

A teardown deletes data. Decide first:

- Which environment. Production (`envs/prod`, `bootstrap/prod/`) and the non-production project (`envs/apps`,
  `bootstrap/`) are separate; take production down first if both go.
- What you keep. Secret values are deleted with their secrets and cannot be restored. Export what you need (the
  Cloudflare tunnel token can be re-issued in Cloudflare; the generated passwords cannot be read back once the secret
  is gone).
- That the state bucket outlives everything: it is the last thing to go, and in practice it stays (section 5).

(owner) Sign in and load the env file.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
source ~/gke-setup.env
gcloud auth application-default login
gcloud auth application-default set-quota-project "${PROJECT_ID}"
export PATH="${PWD}/.tools/bin:${PATH}"
```

Expected: a browser login, then "Quota project ... was added to ADC".

Every destroy below follows the same three steps. They are written out once here and referred to as "the destroy
sequence":

✏️ (owner) Plan, read, apply the saved plan. Replace `<root>` with the directory (`envs/prod`, `envs/apps`, ...).

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir="<root>" init -input=false
tofu -chdir="<root>" plan -destroy -out=destroy.tfplan
tofu -chdir="<root>" show destroy.tfplan
tofu -chdir="<root>" apply destroy.tfplan
rm -f "<root>"/destroy.tfplan
```

Expected: the plan lists the resources you mean to delete and nothing else; read every line of `show` before the
`apply`. The `apply` uses the saved plan, so it runs exactly what you read. A plan that stops with
`Instance cannot be destroyed` names a `prevent_destroy` (section 6). A saved plan is encrypted like the state
(`enforced = true` on the plan), and `*.tfplan` is git-ignored; the `rm` removes it.

## 1. The order

Reverse of how it was built: what depends on something goes first.

| Step | Root | Why this position |
| --- | --- | --- |
| 1 | `github/` (optional) | Independent of the clouds; repositories are archived, never deleted (section 2). |
| 2 | `envs/prod` | The production cluster, secrets and CI-facing identity; needs `bootstrap/prod/` for its state. |
| 3 | `bootstrap/prod/` | Production state backend, KMS key and CI identities. |
| 4 | `envs/apps` | The non-production cluster and its secrets; needs `bootstrap/` for its state. |
| 5 | `bootstrap/` | The state backend, KMS key and CI identities. Its own state lives in the bucket it creates. |

After step 5 nothing of this repository is left in Google Cloud except the KMS key ring and key (never deletable),
the state bucket if you keep it, and the project itself (not managed here).

## 2. `github/` (owner)

What blocks a destroy:

- `prevent_destroy` on every repository and Pages site (`modules/github-repository`): the plan fails outright.
- `archive_on_destroy = true`: with the lifecycle lifted, a destroy still only archives a repository; it never deletes
  one.
- `make github-apply` runs the policy check with every `allow_*` false, so it stops at any destroy. Only
  `scripts/github-apply.sh --allow-destroy` lets one through, after the two protections above are lifted.

Usually you do not tear this root down: archiving the repositories is a decision for the GitHub organization, not for
this repository. If you do:

1. Lift the protection on a local branch (never merged): remove the two `lifecycle { prevent_destroy = true }` blocks
   in `modules/github-repository/main.tf`.
2. Export the token as in [github-settings-and-export.md](setup/github-settings-and-export.md#apply-and-check-the-settings-as-code) and the state inputs, then
   run the destroy sequence for `github/` (all `tofu -chdir=github`).
3. `unset GITHUB_TOKEN`, then throw the branch away without merging it.

Expected: the plan lists the repositories as `destroy`; the apply archives them. To keep a repository out of the
destroy, `tofu -chdir=github state rm '<address>'` first (state only; nothing in GitHub changes).

## 3. `envs/prod` (owner)

What blocks a destroy:

- Cluster deletion protection: `envs/prod/main.tf` sets `deletion_protection = true` on the `gke` module. The plan
  of a destroy fails with the provider's deletion-protection error.
- The secrets key (`modules/gcp-gke-secrets-key`) has `prevent_destroy` on the key ring and the key (section 6).
- CI's policy guards `destroy` and `deletion-protection`; irrelevant here, since CI is not used.

Lift cluster protection deliberately, in two applies. The change is a local edit you do not commit:

1. In `envs/prod/main.tf`, change `deletion_protection = true` to `false` in the `gke` module call.
2. Plan and apply that alone (a normal reviewed apply, saved plan).

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir=envs/prod plan -out=unprotect.tfplan
tofu -chdir=envs/prod show unprotect.tfplan
tofu -chdir=envs/prod apply unprotect.tfplan
rm -f envs/prod/unprotect.tfplan
```

Expected: `Plan: 0 to add, 1 to change, 0 to destroy.` (the cluster's `deletion_protection`). The same edit and apply
is `envs/apps` in section 5: there the `gke` module uses the default (`true`), so add `deletion_protection = false`
to its call.

3. Take the key ring and key out of the destroy, because they cannot be deleted (section 6). Forget the module in
   state; nothing in the cloud changes:

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir=envs/prod state rm module.gke_secrets_key
```

Expected: `Successfully removed N resource instance(s).` A later plan treats the key as unmanaged. (The cluster's
`database_encryption_key` points at that key: the cluster must be destroyed before the key's versions are destroyed.)

4. Run the destroy sequence for `envs/prod`.

Expected: the plan deletes the cluster, node pool, network, secrets containers (and with them every secret version),
service accounts and the workload identity pool. The apply ends `Destroy complete!`. Secret Manager secrets have
no deletion protection in this repository; a destroyed secret is gone.

(owner) Check what is left in the project.

```bash
gcloud container clusters list --project="<project-id>"
gcloud secrets list --project="<project-id>"
```

Expected: empty lists.

## 4. `bootstrap/prod/` (owner)

What blocks a destroy: `prevent_destroy` on the key ring, the key and the state bucket (`modules/gcp-state-backend`),
and the bucket's `force_destroy = false`, which makes a destroy of a non-empty bucket fail. This root's state lives in
the bucket it creates, so destroying the bucket removes the state you are using. In practice leave the backend in place
(section 5) and destroy only what is not part of it.

To remove the CI identities and keep the backend:

1. Read what is in state.

```bash
cd ~/Documents/projects/k8s/repo/lodestar-infra
tofu -chdir=bootstrap/prod state list
```

Expected: the APIs, `module.state.*`, `module.ci_planner`, `module.applier` and the custom role.

2. Forget the backend (state only; nothing in the cloud changes), then run the destroy sequence.

```bash
tofu -chdir=bootstrap/prod state rm module.state
```

Expected: `Successfully removed N resource instance(s).` The destroy plan then lists the planner, the applier, their
pools and grants. Review it, apply it.

The enabled APIs are `google_project_service` resources with `disable_on_destroy = false`: the destroy forgets them
and leaves the APIs on.

## 5. `envs/apps`, then `bootstrap/` (owner)

`envs/apps`: the same as section 3. Lift the cluster protection (add `deletion_protection = false` to the `gke` call in
`envs/apps/main.tf`, plan, apply), forget `module.gke_secrets_key`, then run the destroy sequence for `envs/apps`.

Expected: the plan deletes the cluster, node service account, network, WIF pool and deployers, secret
containers and the budget. Checks: `gcloud container clusters list --project=<project-id>` and
`gcloud secrets list --project=<project-id>` show nothing of the platform.

`bootstrap/`: the same rules as `bootstrap/prod/` (section 4). It also holds the two Secret Manager containers of
the read-only GitHub App (`lodestar-github-app-id`, `lodestar-github-key`); a destroy deletes them with their versions.
Forget `module.state`, then run the destroy sequence for `bootstrap/`. Forget `module.openbao_unseal` too, and
`module.platform_backups` if the backups are on: the ring, the key and both backup buckets carry `prevent_destroy`, and the
destroy plan fails while they are in the state.

### What stays, and what to do about it

- **The state bucket.** It is versioned, `force_destroy = false` and under `prevent_destroy`. To delete it for real you
  must first leave it: migrate every root's state out (remove the backend and encryption blocks from the root's untracked
  `override.tf` or `backend.tf`, then `tofu init -migrate-state`; the roots under `envs/` read the bucket from
  `backend.tf`, so edit it locally and never commit that edit), then empty
  **every version** of **every object**, because a versioned bucket keeps noncurrent versions:

```bash
gcloud storage rm --recursive --all-versions "gs://<state-bucket>/**"
```

  Expected: every object and noncurrent version is listed and removed. Then delete the bucket by hand, because its module was
  forgotten above and no destroy knows it: `gcloud storage buckets delete "gs://<state-bucket>"`. A bucket that still
  holds a version is refused. This deletes the history you would use to restore state
  ([opentofu.md, restore state](deploy/state-import-apply.md#restore-state-from-an-earlier-object-version)); do it last, or never.
  Never add a retention policy with `is_locked = true`: a locked policy cannot be undone.

- **KMS key rings and keys.** Cloud KMS never deletes them (section 6).
- **The project.** Not managed here. Deleting it is a Google Cloud action
  (`gcloud projects delete <project-id>`, owner only, 30 days to undelete) and takes everything in it, the bucket
  included. This command was not run while writing this page.

## 6. What cannot be deleted, and the protections you lift

| Thing | Protection | What happens instead |
| --- | --- | --- |
| KMS key ring and key (state key; the GKE secrets key; the OpenBao unseal key) | `prevent_destroy`; also Cloud KMS has no delete for key rings or keys | The key and ring stay in the project forever (they cost nothing without active versions). You destroy the key's **versions**. |
| State bucket | `prevent_destroy`, `force_destroy = false`, versioning | Stays unless you empty every version (section 5). |
| Repositories (`github/`) | `prevent_destroy`, `archive_on_destroy` | Archived, never deleted. |
| GKE clusters | `deletion_protection` | Lift in code, apply, then destroy (sections 3 and 5). |
| Secret Manager secrets | none | Deleted with all versions; the value is gone. |

### Destroy the versions of a KMS key (owner)

A version is not deleted at once: it moves to `DESTROY_SCHEDULED` and is destroyed after the key's scheduled-destruction
delay (30 days unless the key was created with another; the OpenBao unseal key sets 30 days; the other keys do not set
`destroy_scheduled_duration`, so the default applies). Until then you can still restore it.

🔍 List the versions.

```bash
gcloud kms keys versions list --key="<key>" --keyring="<key-ring>" --location="<region>" --project="<project-id>"
```

Expected: one line per version with its `STATE`.

✏️ (owner) Schedule the destruction of one version. Do this only when nothing still reads data encrypted with it: the
GKE secrets key for a cluster that no longer exists, a state key after the last state object is gone.

```bash
gcloud kms keys versions destroy "<version>" --key="<key>" --keyring="<key-ring>" --location="<region>" --project="<project-id>"
```

Expected: the version's state is `DESTROY_SCHEDULED`. Repeat for every enabled version. **Never destroy the versions of
a state key while any root still stores state encrypted with it**: the state becomes unreadable and unrecoverable.

### Lifting `prevent_destroy` (owner)

`prevent_destroy` is a block in the `.tf` file: there is no flag. Remove the `lifecycle` block on a local branch, run
the destroy sequence, and throw the branch away. Every lift is its own deliberate edit; never merge one.

## 7. After the teardown

- (owner) Delete the local files that point at the old platform: `~/gke-setup.env`, `~/prod-setup.env` and the
  untracked `terraform.tfvars` and `override.tf` files of the roots you destroyed. Do not paste them anywhere.
- (owner) In GitHub, delete the Actions secrets and variables of this repository that name the destroyed project
  ([ci-identity.md](setup/ci-identity.md)); the weekly drift and plan jobs fail until you do, or until
  the roots exist again.

## 10. Rollback and teardown notes

A short list; nothing here has been run.

- **`deletion_protection`** on the cluster: a destroy of `module.gke` is refused until `envs/prod/main.tf` passes
  `deletion_protection = false` to the module and that change is applied. Nothing but a deliberate edit turns it off.
- **`prevent_destroy`** on the production state key ring, key and bucket (`bootstrap/prod`), and on the secrets key
  ring and key (`envs/prod`): a plan that would destroy them fails. Cloud KMS keeps key names and never fully
  deletes a ring. Never remove the protection to "clean up".
- **To undo a bad `envs/prod` apply** that has not served traffic: fix the code and apply a reviewed plan (once CI
  applies production, a revert PR, merged and approved). A destroy
  of anything is a hard stop that needs your explicit review.
- **Teardown order, if it is ever needed:**
  1. Remove the workloads and the Cloudflare routes and tunnel (no traffic first).
  2. Delete the production secrets only after their values are saved elsewhere: they are not recoverable.
  3. Set `deletion_protection = false` for the cluster, apply, then `tofu -chdir=envs/prod destroy` (the key ring and
     key stop it; remove them from state with `tofu -chdir=envs/prod state rm` rather than lifting `prevent_destroy`).
  4. Delete the 8 secrets and 2 variables of the production planner (the rollback of
     [CI identity runbook section 9](setup/ci-identity.md#rollback-of-the-production-planner)) and the
     `production` environment variables of step 9.
  5. The state bucket and its key come last, and are removed by deleting the project
     (`gcloud projects delete "${PROD_PROJECT_ID}"`), which Google keeps recoverable for 30 days.
