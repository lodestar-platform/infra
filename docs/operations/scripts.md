# The scripts: one library, one convention

Every script under `scripts/` follows the Lodestar shell standard (draft 6, 2026-12-14; it lives in the planning repository, not here).
This page is the repository's own reference for it: the conventions, the library's functions, each script's exit codes, what is frozen, what a
merge needs and how to write a new script. `tests/docs-sync.bats` keeps the library table, the script list and the exit codes in step with
the code, and `tests/shell-standard.bats` checks the rules that can be read off the scripts.

What each script is for, in one line each: [scripts/README.md](../../scripts/README.md).

Two kinds of script live side by side:

- **People's scripts** (`github-apply.sh`, `github-import-ids.sh`, `github-settings-check.sh`, `names.sh`, `policy.sh`, `tools.sh`) behave alike;
  all but `names.sh` and `tools.sh` source `scripts/lib/common.sh`. `make` runs them, and so does CI.
- **CI scripts** (`ci-*.sh`) are called by the workflows. They never source `common.sh`: the apply path keeps its own exit codes and output,
  frozen below. `ci-plan.sh`, `ci-plan-policy.sh` and `ci-apply.sh` source only `scripts/lib/redaction.sh`.

`scripts/safe_extract.py` is the archive extractor `tools.sh` calls; it is Python and outside the shell standard.
`scripts/registry_check.py [DIR]` (`make registry-check`) checks the [project registry](../../registry/README.md); exit 0 no problem, 1 problems, 2 misuse.

`tools.sh` downloads with `curl --retry 3 --retry-delay 5 --retry-connrefused`: curl itself retries a timeout or an HTTP 408, 429, 500, 502, 503 or 504 (never `--retry-all-errors`; a 404 fails at once), and the sha256 check stays the only trust. A connection reset is not in curl's list: `tools.sh` wraps the call in a loop of at most 3 attempts, 5 s apart (`sleep`), that repeats only on curl exit 35, 52 or 56, prints `⚠ download of <tool> reset (curl exit N), attempt K of 3` for each repeat, and fails at once on any other exit with curl's own status (`tools: download of <tool> <version> failed (curl exit N)`, plus `after 3 attempts` for a reset). Worst case, each tool takes about an hour (3 attempts x curl's 4 tries x the 300 s `--max-time`), though a real reset fails in seconds. A partial file from a failed try is overwritten by the next (`-o`) and never reaches the sha256 check.

## Conventions

- **The standard.** Rule IDs (`S01` to `S95`, `C01` to `C11`) are the standard's. A script that departs from a rule says so with a comment
  `# standard Sxx: reason` beside the code (S91); `tests/shell-standard.bats` accepts the comment only with a rule and a reason, excuses that
  script from that rule's check, and prints how many there are per rule.
- **Output.** All of a script's messages go to stderr, through the library: `info`, `ok`, `warn`, `err`, `die`, `step`, and `pass`, `fail` and
  `summary` for checks. The glyphs: `▶` a command that changes something (`run`), `▷` a command that only reads (`run_read`, `retry`, under
  `--verbose`), `✓` ok, `✗` failure, `⚠` warning, `==>` a step. `INFRA_ASCII=1` gives `>`, `<`, `OK`, `FAIL` and `WARN`. Colour only on a
  terminal, never under `NO_COLOR`. Under `GITHUB_ACTIONS=true`, `warn` and `err` print a `::warning::` or `::error::` annotation instead of the plain line, and `fail` prints its `✗` line and an `::error::` line.
- **Verbose.** `--verbose` (`-v`), `INFRA_VERBOSE=1` and `V=1 make <target>` all turn on the `▷` lines: each read command the script runs,
  with its arguments masked by `redaction::redact`. A change always prints its `▶` line. `verbose_on` exports `INFRA_VERBOSE=1` so a script
  the script starts prints its own.
- **Help.** `-h` and `--help` print the script's header comment on stdout and exit 0 (`usage_from_header`); misuse prints the same header on
  stderr and exits 2. So the header is the usage: purpose, `Usage:`, `Env:`, `Exit codes:`, and what the script does.
- **Stdout.** A script's stdout is either **data** (parsed by other code, never decorated) or **for people**, never both. Every script
  declares which with exactly one `# stdout:` line in its header: `data (...)` naming the lines it prints, `for people (...)`, or `none`.
  The data scripts are `github-import-ids.sh`, `github-settings-check.sh`, `names.sh`, `policy.sh` and `tools.sh list`. Progress, warnings
  and errors go to stderr; `tools.sh install` is the one exception, with its `# standard S20` comment.
- **Dry run.** `DRY_RUN=1` makes `run` print its `▶` line and run nothing; `tools.sh` also takes `--dry-run`. The apply script never has a
  `--yes`: it asks for a word on the terminal (`confirm_word`).
- **Run-wide variables.** `INFRA_VERBOSE`, `INFRA_BANNER` (`box`, `plain`, `group` or `off`), `INFRA_ASCII`, `INFRA_SCRIPT` (the name shown),
  `DRY_RUN`, `NO_COLOR`, `TERM` and `GITHUB_ACTIONS`. Each script's header lists these and the ones that are its own.
- **Exit codes.** The same everywhere, from the standard (S55): `0` done, `1` a failure, `2` misuse or a refusal (a missing variable, no
  terminal), `3` a policy refusal, `124` a timeout, `127` a missing tool (the message says `make tools`), `129`, `130` and `143` stopped by
  `HUP`, `INT` or `TERM`. A script may add codes from 4 to 123 for its own cases and lists them in its header (`ci-apply.sh`: 4, 5, 6). The CI
  scripts keep the codes the workflows test (below), so some use `1` where the standard says `2` (a missing argument from `${1:?}`, bad input); the `# standard S31` and `# standard S55` comments in their headers say where.

## The library

`scripts/lib/common.sh` (it sources `redaction.sh`) and `scripts/lib/redaction.sh` are libraries: sourcing defines functions and runs nothing.
A script sources `common.sh` from its own directory and calls `lib_init`; a name starting with `_` is private. Every function below is public.

### `scripts/lib/common.sh`

| Function | What it does | Arguments, return |
| --- | --- | --- |
| `lib_init` | Once per script: refuses bash older than 4.4 (exit 2), sets `-Eeuo pipefail`, installs the ERR trap, the EXIT trap (the cleanup registry) and the INT, TERM and HUP traps (130, 143, 129); turns on verbose when `INFRA_VERBOSE` is on. | none |
| `info`, `ok`, `warn`, `err` | One line on stderr with the script's name: plain, `✓`, `⚠`, `✗`. Under `GITHUB_ACTIONS`, `warn` and `err` print a `::warning::` or `::error::` annotation instead of the plain line. | `TEXT...` |
| `die` | `err`, then exit. | `MESSAGE [CODE]`: 1 by default, 2 for misuse or a refusal, 127 for a missing tool |
| `step` | A `==>` line naming a phase. | `TEXT...` |
| `pass`, `fail` | One `✓` or `✗` line per thing checked, kept for the `summary` table; `fail` adds an `::error::` line under `GITHUB_ACTIONS`. | `TEXT...` |
| `summary` | The table of passes and fails, then the result line with the time taken; exits 1 when a check failed. | `[TEXT]`: the result when no check was counted |
| `run_banner` | The run's header on stderr: title, repository and git state, UTC time, the command (masked). A box on a terminal, a `::group::` under `GITHUB_ACTIONS`, plain lines otherwise; `INFRA_BANNER` picks. | `TITLE [ARG...]` |
| `run` | Prints `▶ CMD` (quoted so it can be pasted, masked) and runs it; with `DRY_RUN=1` it only prints. Use it for anything that changes something. | `CMD...`: the command's status |
| `run_read` | A read: prints `▷ CMD` when verbose is on, then runs it, also under `DRY_RUN`. | `CMD...`: the command's status |
| `verbose_on` | Turns the `▷` lines on and exports `INFRA_VERBOSE=1`; a script's parser calls it for `--verbose` and `-v`. | none |
| `dry` | True when `DRY_RUN` is on. | return 0 or 1 |
| `is_on` | The boolean setting `NAME`: 0 for `1`, `true`, `yes`, `on`; 1 for `0`, `false`, `no`, `off` or empty; any other value exits 2 with `use 1 or 0`. | `NAME [DEFAULT]` |
| `retry` | An idempotent read, tried up to `--attempts` times (default 3), each under `timeout --kill-after=10`; the pause starts at `--delay` (default 10) and doubles to 60. It prints the `▷` line; it never wraps a change. | `[--attempts N] [--delay S] [--discard-stderr \| --stderr-to FILE] [--only-timeouts] --timeout S -- CMD...`: the last try's status, 124 on a timeout. With `--only-timeouts`, a network timeout or a reset connection that the command reports itself (`TLS handshake timeout`) counts as a timeout |
| `need_cmd` | Every named tool exists, else exit 127 with `run make tools`. | `NAME...` |
| `need_env` | Every named variable is set and not empty, else exit 2; the value is never printed. | `NAME...` |
| `need_file` | The file exists and, when given, has the mode, else exit 1. | `PATH [MODE [HINT]]` |
| `need_secret_file` | A secret file is a regular file, not a symlink, yours, mode 600 or stricter; never reads it. Exit 2 otherwise. | `PATH [HINT]` |
| `refuse_root` | Exit 2 when run as root. | none |
| `org_default` | Prints the GitHub organization the scripts use when none is given; the only place that names it. | none |
| `confirm_word` | The owner types the word on `/dev/tty`: no override and no unattended answer. No terminal exits 2, a wrong word exits 1. | `WORD` |
| `cleanup_add` | Registers paths the EXIT trap removes, whatever the exit. Scripts register and never set the traps themselves. | `PATH...` |
| `display_path` | A path as a person reads it: repo-relative under the repository, `~/...` under `$HOME`. | `PATH`: prints it |
| `usage_from_header` | The header comment of the file (after the shebang, up to the first line that is not a comment), without its `# `: what `-h` prints. | `FILE`: prints it |
| `usage_error` | `err` the message, print the script's `usage` function on stderr, exit 2. | `MESSAGE` |

### `scripts/lib/redaction.sh`

Sourced by the CI scripts and, through `common.sh`, by the people's scripts. It sets no trap and has no exit code of its own.

| Function | What it does | Arguments, return |
| --- | --- | --- |
| `redaction::redact` | Stdin to stdout, replacing every `TF_VAR_*` value (except region and zone) and every `REDACT_*` value with `***`, longest first. | stdin, stdout |
| `redaction::mask_json` | For each variable named in `INFRA_MASK_JSON` that holds JSON, registers every leaf with `::add-mask::` and exports it as `REDACT_LEAF_<n>`. A value that is not JSON exits the sourcing shell with 1 and prints no value. | none: reads `INFRA_MASK_JSON` |
| `redaction::error_clauses` | A tofu log on stdin; prints at most 20 `Error: <clause>` lines, redacted and cut at the first `: ` so API detail never prints. | stdin, stdout |

## Exit codes per script

From each script's `Exit codes:` header line; `tests/docs-sync.bats` compares this table with the headers. The signal codes 129, 130 and 143 are
listed where the script's header lists them.

| Script | Codes | What they mean |
| --- | --- | --- |
| `scripts/ci-apply.sh` | 0, 1, 4, 5, 6 | applied and verified; usage or invalid `INFRA_MASK_JSON`; refused (no plan, symlink, bad digest, not encrypted); the apply or verify plan failed; applied but the verify plan shows changes |
| `scripts/ci-changed.sh` | 0, 1, 2 | done (`run=true` or `run=false` written); no root argument; unknown root |
| `scripts/ci-github-inputs.sh` | 0, 1 | done; a required variable missing, an empty private input, or a failed `gh` read |
| `scripts/ci-plan-encrypted.sh` | 0, 1 | the file is an encrypted plan; anything else |
| `scripts/ci-plan-policy.sh` | 0, 1, 3 | no hit, or every hit allowed; the plan JSON or an input is bad; a hit no allow input lets through |
| `scripts/ci-plan.sh` | 0, 1 | planned; any failure |
| `scripts/ci-superseded.sh` | 0, 1, 2 | done (`superseded=true` or `false` written); a commit or ref missing, or not an ancestor; usage error |
| `scripts/github-apply.sh` | 0, 1, 2, 3, 127, 129, 130, 143 | applied and the after-check found no changes, or declined; a failure; misuse, no token or no terminal; a policy hit; a tool missing; a signal |
| `scripts/github-import-ids.sh` | 0, 1, 2, 127, 129, 130, 143 | written and validated; a failed read or init; misuse; a tool missing; a signal |
| `scripts/github-settings-check.sh` | 0, 1, 2, 127, 129, 130, 143 | every check OK, SKIP or INFO; a check failed; misuse; a tool missing; a signal |
| `scripts/names.sh` | 0, 1, 2, 127 | done or `--report`; a violation or a bad exception; misuse or `NAMING.md` unreadable; a tool missing |
| `scripts/policy.sh` | 0, 1, 2, 127, 129, 130, 143 | no failed check; a failed check, an unparsed file or no result; misuse; a tool missing; a signal |
| `scripts/scripts-skeleton.sh` | 0, 1, 2, 127, 129, 130, 143 | done; the file is missing or a command failed; misuse; `wc` missing; a signal |
| `scripts/tools.sh` | 0, 1, 2, 143 | done; a refused or failed install (curl's own status when a download fails); misuse; stopped by `TERM` |

## Frozen contracts

The apply path is what CI applies with, so what it prints and returns is pinned (C01):

- **The goldens.** `tests/apply-path-golden.bats` runs `ci-apply.sh`, `ci-plan.sh`, `ci-plan-policy.sh` and `ci-plan-encrypted.sh` against stub
  `tofu` binaries through every exit path, and compares the streams a caller reads against the files in `tests/golden/apply-path/`: the log
  (stdout and stderr), the summary file, `GITHUB_OUTPUT`, `GITHUB_ENV` and the exit code.
- **The real tool.** `tests/apply-path-tofu.bats` runs the same scripts against the pinned `tofu` with no cloud, so the real `Apply complete!`
  and `Saved plan is stale` texts that `ci-apply.sh` parses stay what it expects.
- **The exit codes the workflows test.** `apply.yml` tests `ci-plan-policy.sh`'s `3` and passes on `ci-apply.sh`'s `4`, `5` and `6`; `ci-superseded.sh`
  and `ci-changed.sh` write the step outputs the workflows read. That is why the CI scripts use `1` for bad input where the standard says `2`.
- **Nothing printed.** Every token, ID and address in a test is a `SENTINEL-*` literal that no stream may contain.

A change to a golden file, to one of these tests' expectations, or to an exit code the workflows test is a deliberate change (C03). It goes in
its own commit, and the pull request says why. `UPDATE_GOLDEN=1 bats tests/apply-path-golden.bats` rewrites the files; read the diff before
committing it. A refactor passes these tests unchanged.

## The merge protocol

What the repository already requires; nothing here is new.

1. **Work on a branch, open a pull request.** `main` takes pull requests only: squash merges, no force push, no deletion, no bypass (the
   `main` ruleset, code in `github/`).
2. **The title is a Conventional Commit** (`type(scope)!: subject`; the types and the scope words are in `NAMING.md` and `pr-title.yml`). A
   squash merge makes it the commit message on `main`. The required check **PR title (Conventional Commits)** enforces it.
3. **`make check` passes** locally, capped: `systemd-run --user --scope -p MemoryMax=8G -p MemorySwapMax=0 make check` (`AGENTS.md`). It runs
   `fmt`, `tofu-validate`, `lint`, `test` (`tofu test` and every bats file), `scripts-lint`, `secrets-check`, `actions-check`,
   `names-check`, `docs-check`, `docs-style-check` (needs Docker) and `registry-check`.
   CI runs the same gates from the same pinned tools (`make tools`).
4. **The required checks are green and the branch is up to date:** **CI OK** (it fails unless every other job passed) and **PR title
   (Conventional Commits)**.
5. **The pull request template is filled in:** what and why, how it was tested (and what was not run), and the checklist: `make check` passed,
   no project IDs, numbers, accounts, e-mail addresses or secrets in the diff, the title is a Conventional Commit.
6. **Names follow `NAMING.md`;** an exception needs a line in `tools/naming-exceptions.txt` with its kind and reason.
7. **A change to `envs/apps` or `envs/prod` is applied by CI after the merge,** only when the owner approves the run in the `apply-<root>`
   environment; `plan.yml` shows the plan summary on the pull request first. `bootstrap/`, `bootstrap/prod/` and the `github/` root are applied
   by the owner by hand (`make github-apply` for `github/`).
8. **A script change never breaks CI or a local run.** Pin the contract first (C01), change one thing per commit, and keep the apply path's
   goldens unchanged unless the change is deliberate (above).

## Writing a script

Start from `scripts/scripts-skeleton.sh`. It is a working script that shows each convention once, and it has no execute bit on purpose: it is a
template to copy, and `tests/skeleton.bats` runs a copy with `bash`.

```bash
cp scripts/scripts-skeleton.sh scripts/area-verb.sh
chmod 755 scripts/area-verb.sh
```

The checklist:

1. **The name** is kebab-case with an area word first (`NAMING.md`, N5.1): `github-import-ids.sh`, not `import-ids.sh`. Run `make names-check`; it blocks (exit 1, in CI too). Fix the name, or add an exception line with its reason to `tools/naming-exceptions.txt`.
2. **The header** (S02): one sentence of purpose, `Usage:`, `Env:` (every variable the code reads that nothing in it assigns), `Exit codes:` (every
   code the code can return), and exactly one `# stdout:` line: `data (...)`, `for people (...)` or `none` (S20). Lines are 120 columns or fewer. Add the script to the exit-code table
   above; `tests/docs-sync.bats` fails until you do.
3. **`-h` and misuse** (S10): `usage() { usage_from_header "${BASH_SOURCE[0]}"; }`; `-h` and `--help` print it and exit 0; an unknown option calls
   `usage_error`, which prints it on stderr and exits 2. Take `--verbose` and `-v` (S11) and call `verbose_on`.
4. **The library and the traps** (S03, S04, S50, S51): source `lib/common.sh` from the script's own directory and call `lib_init`. It sets strict
   mode and the traps. Register scratch paths with `cleanup_add`; never set a trap yourself.
5. **Output** (S20, S21): messages through `info`, `ok`, `warn`, `err`, `step`, `pass`, `fail` and `summary`, never a literal glyph. Stdout is
   data or for people, never both, and a data script says so.
6. **Guards first:** `need_cmd` for each tool (exit 127), `need_env` or `need_secret_file` for inputs, `refuse_root`, before anything changes.
   A change goes through `run`; a read through `run_read` (or `retry`, for a network read, with a timeout).
7. **Never print a secret:** pipe output that may hold one through `redaction::redact`; pass secrets by stdin or the environment, never in argv.
8. **Tests** (S82): a bats file that loads `clean-env`, puts stubs for the external tools on `PATH`, keeps `HOME` and temporary files inside
   `BATS_TEST_TMPDIR`, and checks `-h`, misuse, each exit code and the stdout contract. Add the script to `tests/script-headers.bats`.
9. **Deviations** (S91): where a rule cannot hold, say so beside the code with `# standard Sxx: reason`. `tests/shell-standard.bats` counts them.
10. **Lint:** `make scripts-lint` (shellcheck with the repository's `.shellcheckrc`, then `shfmt -d -i 2 -ci`), and `make check` before the pull
    request.
