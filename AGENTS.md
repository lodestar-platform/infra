# AGENTS.md

## What this is

The platform as OpenTofu: GKE, Cloudflare and the organization's GitHub settings. The repository is public; change it by
pull request. A merge plans `envs/apps` or `envs/prod` when it touches them, and CI applies the plan only after an
approval. `bootstrap/` and `github/` are applied by hand.

## Where to read

| Task | Read |
|---|---|
| any operation | [docs/operations/README.md](docs/operations/README.md) |
| a script | [docs/operations/scripts.md](docs/operations/scripts.md) |
| how CI plans and applies | [docs/operations/deploy/ci-apply-flow.md](docs/operations/deploy/ci-apply-flow.md) |
| the GitHub settings | [github/README.md](github/README.md) |
| a project's entry | [registry/README.md](registry/README.md) |
| what lies where | [README.md](README.md#layout) |
| a name | [NAMING.md](NAMING.md) |

## Commands

```bash
make tools             # once: the pinned tools into ./.tools (needs the network, curl and uv)
make fmt               # checks the format, rewrites nothing
make tofu-validate     # init without a backend, then validate, per root (downloads providers: needs the network)
make test              # tofu test, then bats; in a fresh clone run tofu-validate first
make names-check       # names against NAMING.md
make docs-check        # the Markdown pages: links, commands and paths
make docs-style-check  # how they are written (needs Docker)
make check             # all of it (needs the network and Docker)
```

Cap every local check run, or it can take all memory of the machine:
`systemd-run --user --scope -p MemoryMax=8G -p MemorySwapMax=0 make check`.

## Always

- **Change the docs with the behaviour,** in the same pull request.
- **Give an exception to a name a line in `tools/naming-exceptions.txt`** with its kind and reason, never a blanket
  pattern.
- **Say in the pull request what a plan would change,** and whether anything is deleted or replaced.

## Ask first

- Any command that reads or changes the cloud, Cloudflare or GitHub.

## Never

- `tofu apply` or `make github-apply`: a person applies, or CI after an approval.
- Pass a secret value through OpenTofu: it would stand in the state. `make test` refuses a secret version resource.
- Commit a tfvars file, a project ID, a domain or an address. Git ignores `*.tfvars`, and
  `make registry-check` refuses identifiers in `registry/`; check the rest by hand.
