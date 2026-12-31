# Make the token for a GitHub apply

- **When:** before each `make github-apply`: the token lives for one day.
- **Before you start:** a GitHub account that owns the organization.
- **How long:** not measured.
- **Who:** the owner.

`make github-apply` changes the organization's GitHub settings with a token that only you make. It is a fine-grained
personal access token, limited to the organization, that lives for one day.

## First time

1. Open GitHub and click your picture.
2. Click **Settings**.
3. Click **Developer settings**.
4. Click **Personal access tokens**.
5. Click **Fine-grained tokens**.
6. Click **Generate new token**.
7. Name it `lodestar-github-apply`.
8. Set **Resource owner** to the organization, not your personal account.
9. Set **Expiration** to custom, and pick tomorrow.
10. Set **Repository access** to **All repositories**.
11. Add the permissions of the table below.
12. Click **Generate token**.
13. Copy the token at once. GitHub shows it only once.

## Permissions

GitHub adds a permission as **Read-only**. Change the access where the table says **Read and write**.

| Scope | Permission | Access | What it is for |
| --- | --- | --- | --- |
| Repository | Administration | Read and write | repository settings and rulesets |
| Repository | Contents | Read-only | reading the repositories |
| Repository | Environments | Read and write | environments and their branch policies |
| Repository | Issues | Read and write | pull request labels |
| Repository | Pages | Read and write | the Pages settings |
| Repository | Variables | Read and write | Actions variables |
| Organization | Administration | Read and write | the organization's Actions policies |
| Organization | Members | Read-only | reading who the organization's admins are |

Read-only is enough for a kind that the plan does not change. Read and write on all the rows marked so saves a second
round.

## Each later apply

1. Open **Settings**, **Developer settings**, **Personal access tokens**, **Fine-grained tokens**.
2. Click `lodestar-github-apply`.
3. Check that **Repository access** is **All repositories**.
4. Check the permissions against the table.
5. Click **Regenerate token**.
6. Set the expiry to one day.
7. Copy the new token.

Regenerating gives a new value and keeps the old permissions. To change a permission, click **Edit**, use
**Add permissions** if it is missing, set the access, and click **Update**. An edit keeps the token's value and counts
at once.

## Use it

Run everything from the root of this repository, in one terminal.

1. Set `TF_VAR_state_bucket` and `TF_VAR_state_kms_key_id` with
   [this block](github-settings-and-export.md#apply-and-check-the-settings-as-code), or keep both in an untracked
   `github/*.local.tfvars` file.
2. Log in to the cloud, if you are not logged in: `gcloud auth application-default login`.
3. Read the token without showing it. Run the block, paste the token, press Enter. It works in zsh and bash. Never
   `echo` the token, and never put it in a file or on a command line.

   ```bash
   read -rs GITHUB_TOKEN
   export GITHUB_TOKEN
   ```

4. Run the apply.

   ```bash
   make github-apply
   ```

5. Read the plan ([what the lines mean](../../../github/README.md#applying-owner)). Type `apply` only if it is what you
   expect.
6. Remove the token from the terminal, also when the run failed.

   ```bash
   unset GITHUB_TOKEN
   ```

Expected: the plan's counts and `Policy: no hits.`, the question `Type apply to continue:`, then `Applied.` and
`✓ after-check: no changes`.

Do not use `gh auth token` instead. Its default scopes cannot read the organization's Actions policies, and
`admin:org` would apply in every organization the login can reach.

## When it fails

| Symptom | Cause | Fix |
| --- | --- | --- |
| many `403 Resource not accessible by personal access token` lines on `github_issue_label` | **Issues** is missing or only **Read-only** | edit the token, set Issues to **Read and write**, click **Update**, and run `make github-apply` again. A run that stopped half way is safe to repeat: the next plan shows only what is left |
| `init` stops with `Unable to compute static value` and `depends on var.state_kms_key_id which is not available` (or the bucket's variable) | the two state variables are not set in this terminal. Nothing was planned or applied | set them (step 1 of [Use it](#use-it)) and run again |
| `401` from GitHub | the token is expired, empty or badly pasted | regenerate it and read it again |
| the organization's Actions policies cannot be read, with the token of `gh auth token` | wrong kind of token | use the fine-grained token of this page |
| the run cannot see a repository of the organization | the token has **Only select repositories**, or the wrong resource owner | set **All repositories**. The resource owner cannot be edited: make a new token |
| `net/http: TLS handshake timeout` (or `i/o timeout`, `connection reset by peer`) | the network between this computer and GitHub | if the run stopped, check the connection and run it again |
| `gh secret set` answers `HTTP 403: Resource not accessible by personal access token` | the apply token is still exported, and it cannot write secrets | `unset GITHUB_TOKEN GH_TOKEN`, then run the command again |

More failures of the apply: [troubleshooting](../troubleshooting.md#14-troubleshooting-index).
