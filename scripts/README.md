# Scripts

What each script is for, who runs it, and the page that explains it. The conventions, exit codes and the library's functions are on
[the page about the scripts](../docs/operations/scripts.md). Looking for a task instead? Start at [the operations](../docs/operations/README.md).

## Run by you

CI runs them too, but not `github-apply.sh`.

| Script | What it is for | `make` target | Page |
|---|---|---|---|
| [tools.sh](tools.sh) | installs the pinned tools into `.tools` | `tools` | [workstation](../docs/operations/setup/workstation.md) |
| [github-apply.sh](github-apply.sh) | applies the organization's GitHub settings; **only the owner runs it** | `github-apply` | [settings](../docs/operations/setup/github-settings-and-export.md) |
| [github-import-ids.sh](github-import-ids.sh) | finds the numbers that an import of GitHub settings needs | none | [settings](../docs/operations/setup/github-settings-and-export.md) |
| [github-settings-check.sh](github-settings-check.sh) | checks the GitHub settings that no code manages; only reads | none | [settings](../docs/operations/setup/github-settings-and-export.md) |

## Checks

`make check` and CI run these.

| Script | What it checks | `make` target |
|---|---|---|
| [policy.sh](policy.sh) | the security of every OpenTofu file | `policy-check` |
| [names.sh](names.sh) | the names against [NAMING.md](../NAMING.md) | `names-check` |
| [registry_check.py](registry_check.py) | the [registry of projects](../registry/README.md) | `registry-check` |
| [../tools/docs_check.py](../tools/docs_check.py) | the Markdown pages; a shared copy, not edited here | `docs-check` |
| [../tools/naming_copy.py](../tools/naming_copy.py) | that `NAMING.md` is the shared version; a shared copy, not edited here | `docs-check` |

## Run by CI

The workflows call these: a plan for each pull request, and an apply after the owner approves it. See
[how CI applies](../docs/operations/deploy/ci-apply-flow.md).

| Script | What it is for |
|---|---|
| [ci-changed.sh](ci-changed.sh) | says whether a change needs a plan |
| [ci-github-inputs.sh](ci-github-inputs.sh) | reads the private inputs of the GitHub settings and masks them |
| [ci-plan.sh](ci-plan.sh) | makes the plan, without printing it |
| [ci-plan-encrypted.sh](ci-plan-encrypted.sh) | refuses a plan that is not encrypted |
| [ci-plan-policy.sh](ci-plan-policy.sh) | refuses dangerous changes before anybody is asked to approve |
| [ci-superseded.sh](ci-superseded.sh) | skips an apply when a newer commit replaced it |
| [ci-apply.sh](ci-apply.sh) | applies the approved plan and checks the result |

## Shared parts

| File | What it holds |
|---|---|
| [lib/common.sh](lib/common.sh) | messages, questions and guards of the scripts that people run |
| [lib/redaction.sh](lib/redaction.sh) | takes private values out of what is printed |
| [safe_extract.py](safe_extract.py) | unpacks an archive without leaving its folder |
| [scripts-skeleton.sh](scripts-skeleton.sh) | the start of a new script: [how to write one](../docs/operations/scripts.md#writing-a-script) |
