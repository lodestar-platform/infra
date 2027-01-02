# github

The settings of the GitHub organization's repositories, as code: repository settings, rulesets, environments (with
their branch policies and variables), the repositories' Actions permissions and the pull request labels.

## How it is used

- Applies are local, run by the organization owner with a short-lived fine-grained token (see "Applying (owner)").
  CI does not apply this root.
- Secrets are never managed here, and no token, numeric ID, login, e-mail or domain is written in a tracked file.
- Organization settings (they need a billing e-mail), the 2FA requirement and code security configurations
  are not managed here.
- Every repository gets the Actions variable `SETTINGS_AS_CODE=true`. The template's settings script refuses
  `--apply` where it is set, so these settings cannot be overwritten by accident. No other variable is managed here.
- State lives in the state bucket under the prefix `github`, encrypted like the other roots.

## Private inputs

Set them in an untracked `*.local.tfvars` file (git-ignored) or as `TF_VAR_*`:

| Input | What |
|---|---|
| `release_app_id` | numeric ID of the release GitHub App (bypass actor of the release-tags ruleset) |
| `owner_user_id` | numeric ID of the owner's user (reviewer of the protected environments) |
| `state_bucket`, `state_kms_key_id` | the state bucket and its KMS key, as in the other roots |

## The branch `platform` of `deploy`

Argo CD runs what is signed on `platform`, so three rulesets guard it:

| Ruleset | What it refuses | Who may go past it |
|---|---|---|
| `platform-final` | a forced push, and deleting the branch | nobody, the owner included |
| `platform-owner` | making the branch, and every push to it | the organization's owners, with `make sign-merge` in `deploy` |
| `no-tags` | making any tag in `deploy` | nobody, the owner included |

An App or another person can't push there, also with write access to the repository. An owner can still change a ruleset itself:
this stops mistakes and other accounts, not the owner's own account. A rewound branch would hold only good signatures, which is
why the first ruleset has no exception. A tag `platform` on an old signed commit could do the same, because Argo CD 3.6 compares short
names. `deploy` names the branch in full against that; the ruleset is the second fence.

After the apply, look at what GitHub holds (`ORG` is the organization):

```
gh api "repos/ORG/deploy/rulesets" --jq '.[].name'
```

Expect `main`, `platform-final`, `platform-owner` and `no-tags`.

## Imports

`imports.tf` holds the import blocks keyed by name. Blocks that need a numeric ID (rulesets, deployment policies)
are generated into the untracked `imports.local.tf` by `scripts/github-import-ids.sh` (read-only).
The generated file lists what GitHub has, and each of its blocks filters that list by what the configuration declares
(`local.ruleset_keys` and `local.deployment_policy_keys` in `imports.tf`), so removing an environment, a branch or tag
pattern or a ruleset from the configuration never leaves an import for an address that no longer exists.

The root adopts settings that already exist, so every environment of `repositories.tf` gets an import block, and a plan fails
with `Cannot import non-existent remote object` for one that is not on GitHub yet. A new environment sets
`import_enabled = false` (default `true`, read only by `imports.tf`) and is created instead of adopted. Its deployment
policies need nothing: `scripts/github-import-ids.sh` generates their imports from the environments the API lists, and a new
environment has none. Once the environment exists, the flag may be removed.

## CI

- `plan.yml` plans this root on pull requests that touch it (job `plan-github`), and `drift.yml` plans it weekly on
  `main` and opens an issue "Drift detected in github" when something differs (job `drift-github`). Both also run
  `scripts/github-settings-check.sh` and put its OK, FAIL and SKIP lines in the job summary; in the weekly run a FAIL
  fails the job. One of the checks is that the template's four public images (backend, frontend, waf and the Helm chart) give out an anonymous pull token (public packages). Another is `shared-checks` (below).
- The read-only App cannot see some settings. The REST view returns null for the merge settings (verified through
  GraphQL by the `merge-settings` check), and GitHub returns a ruleset's bypass actors only to callers with write
  access, so the plan lists such a ruleset as `bypass actors not visible to the read-only App` instead of a change and
  the `release-tags-bypass` check says SKIP; the owner's token and applies enforce and verify both.
- The jobs use a read-only GitHub App. Its ID and private key are read from Secret Manager with the planner's keyless
  identity and masked before anything else runs; nothing about the App is in GitHub secrets or variables.
- The owner's user ID, the release App's ID and every numeric ID are read at run time, masked before they are exported,
  and never printed. The plan is never printed or uploaded: the summary holds counts and addresses.
- CI never applies this root. `apply.yml` ignores these paths and only reminds that the owner applies by hand.

## The shared checks of each repository

`shared-checks.json` lists the repositories of the organization. `<org>` stands for the organization name. An entry
has either `workflows` or a `reason`, never both.

- `workflows`: each names the `workflow` file, the `shared` workflow of `pipelines` it must call, and `how`:
  `tag` (`@vX.Y.Z`), `commit` (`@<40 hex> # vX.Y.Z`) or `local` (`./.github/workflows/...`).
- `reason`: why the repository is not checked. Such a repository may also be missing. `orrery` is listed this way: it
  is outside the organization and is checked in its own repository.

The `shared-checks` check fails when a repository that is not archived is missing from the list; when a listed
workflow file cannot be read; when no job calls the shared workflow as `how` says; when `CI OK` in `ci.yml` does not
need that job; when the commit is not the commit of its tag; and when a newer release of `pipelines` is more than
30 days old. It reads the files and prints names and verdicts only.

For a new repository:

1. Add the shared workflow to it ([The baseline](https://github.com/lodestar-platform/pipelines/blob/main/docs/baseline.md) of `pipelines`). Put the calling job in the `needs`
   of `CI OK`.
2. In the same week, add it to `shared-checks.json` in a PR here. A repository with no workflows gets a `reason`.
3. Check that the read-only App can read its contents.

## First time

1. Run `make github-init` once, locally, with the state inputs set and your own cloud login. It creates the root's
   empty encrypted state; the CI identity is read-only and cannot. It is safe to repeat.
2. The CI plan needs that state to exist: it fails with a clear message until then. Review the CI plan.
3. Then `make github-apply`.

## Applying (owner)

Applies are local and guarded: the same policy check CI runs on plans runs here, with every allowance off, and a hit
stops before anything is applied.

1. Make the token, set the state inputs and log in to the cloud: [Make the token for a GitHub apply](../docs/operations/setup/github-apply-token.md).
   It is a one-day fine-grained token for the organization only, read with `read -rs GITHUB_TOKEN` and exported; never
   `gh auth token`.
2. Run `make github-apply`. It derives the private inputs (never printed), generates the import blocks, plans, prints
   the counts (with imports), one line per change (`create`, `update`, `delete`, `replace`, `import` or
   `import+update`, with the names of the changed attributes, never a value) and the policy result, and asks `Type apply to continue:`. Only `apply` applies the saved plan;
   anything else exits without applying. With `GITHUB_APPLY_SHOW_FULL=1` it also prints the full plan before the
   prompt; that view holds IDs, so keep it on your screen.
   The first apply lists `import+update ... (sensitivity only: same values)` for the environments and the
   release-tags ruleset, and provider-only attributes (such as `archive_on_destroy`) on the repositories. Neither
   changes anything in GitHub.
3. Run `unset GITHUB_TOKEN`. The token can simply expire: an expired token cannot be used, and you regenerate it
   next time.
