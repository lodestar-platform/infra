#!/usr/bin/env bash
# The template of a script: count the lines of a file and print the count. Copy it and rename it by NAMING.md.
#
# Usage: scripts/scripts-skeleton.sh [-v|--verbose] [FILE]     (FILE defaults to this script)
#        scripts/scripts-skeleton.sh -h | --help              (this text on stdout, exit 0)
#   -v, --verbose  print each read command as a masked ▷ line on stderr (INFRA_VERBOSE=1, V=1 make)
# Env: TMPDIR (the scratch directory's parent), INFRA_VERBOSE, INFRA_ASCII, INFRA_SCRIPT, NO_COLOR, TERM,
# GITHUB_ACTIONS (the library's, see scripts/lib/common.sh).
# Exit codes: 0 done; 1 FILE is missing or a command failed; 2 misuse; 127 wc missing;
# 129, 130, 143 stopped by HUP, INT or TERM.
# stdout: data (one line, `lines N`); progress, the ✓ line and errors go to stderr.

# Template notes (delete this block in a copy). They are not in the header, so -h does not print them.
# - Mode 644 on purpose: this is a template to copy, not a script to run; tests/skeleton.bats runs a copy with bash.
# - S01: the shebang above. S02: the header (purpose, Usage, Env, Exit codes; -h prints it).
#   S20: its stdout: line says what stdout carries: data (...), for people (...) or none.
# - S03, S50, S51: lib_init sets strict mode and the ERR, EXIT and signal traps;
#   a script registers paths with cleanup_add and sets no trap.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# S04: the library, by a path relative to this script; the directive lets shellcheck follow it.
# shellcheck source=lib/common.sh
source "${here}/lib/common.sh"
lib_init

# S10: -h and --help print the header on stdout and exit 0;
# an unknown option or an extra argument prints it on stderr and exits 2.
usage() { usage_from_header "${BASH_SOURCE[0]}"; }
# S11, S95: --verbose turns on the ▷ lines of the reads; the other arguments are the script's own.
args=()
for a in "$@"; do
  case "${a}" in
    -v | --verbose) verbose_on ;;
    *) args+=("${a}") ;;
  esac
done
set -- ${args[@]+"${args[@]}"}
case "${1:-}" in
  -h | --help) usage && exit 0 ;;
  -*) usage_error "unexpected option: $1" ;;
esac
[[ $# -le 1 ]] || usage_error "at most one FILE, got $#"

# Guards first, before anything runs: a missing tool is exit 127, a missing file is exit 1.
need_cmd wc
file="${1:-${BASH_SOURCE[0]}}"
need_file "${file}"

step "count the lines of $(display_path "${file}")"
# S52: a scratch directory is created private by mktemp -d, and the registry removes it at every exit.
scratch="$(mktemp -d "${TMPDIR:-/tmp}/scripts-skeleton.XXXXXX")"
cleanup_add "${scratch}"
# A read goes through run_read (it prints the ▷ line under --verbose);
# a change would go through run (the ▶ line, and DRY_RUN=1 skips it).
run_read wc -l <"${file}" >"${scratch}/count"
lines="$(tr -d ' ' <"${scratch}/count")"
# S21: the ✓ and ✗ lines come from pass and fail, never a literal glyph;
# summary ends the run and exits 1 when a check failed.
shown="$(display_path "${file}")"
if [[ "${lines}" =~ ^[0-9]+$ ]]; then
  pass "${shown} has ${lines} lines"
else
  fail "the count of ${shown} is not a number"
fi
printf 'lines %s\n' "${lines}"
summary
