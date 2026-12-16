# AGENTS.md

Rules for agents and people working in this repository.

- Names follow [NAMING.md](NAMING.md).
- `make names-check` blocks: it exits 1 on a name that breaks it (`scripts/names.sh check`; `--report` lists without failing). Fix the name, or add an exception line to `tools/naming-exceptions.txt` with its reason.
- An exception needs a line in `tools/naming-exceptions.txt` with its kind and reason, never a blanket pattern.
- Every local check run is capped: `systemd-run --user --scope -p MemoryMax=6G -p MemorySwapMax=0 make check`.
