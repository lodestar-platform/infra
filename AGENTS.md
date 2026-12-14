# AGENTS.md

Rules for agents and people working in this repository.

- Names follow [NAMING.md](NAMING.md).
- `make names-check` reports the names that break it (`scripts/names.sh check --report`; blocking once the rename PRs have landed).
- An exception needs a line in `tools/naming-exceptions.txt` with its kind and reason, never a blanket pattern.
- Every local check run is capped: `systemd-run --user --scope -p MemoryMax=6G -p MemorySwapMax=0 make check`.
