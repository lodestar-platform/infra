#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# shellcheck disable=SC2016 # single quotes are meant: patterns and script text, not shell to expand
# The Lodestar shell standard (S90): the rules that can be read off the scripts statically, each in a test named after its rule, run over every
# script under scripts/ (the skeleton and the apply-path scripts included) and the two libraries.
# A `# standard Sxx: reason` comment in a file excuses it from that rule's check (S91); the last test counts them.
# Held elsewhere, not repeated here: tests/script-headers.bats checks each header against the code (S02, S20, S55: the variables and exit codes
# it names are the ones the script reads and returns) and that -h prints it (S10); this file checks the shape of every header and the rest.

bats_require_minimum_version 1.5.0
load clean-env
load header

# The rules of the standard this repository follows (draft 6, 2026-12-14). The standard lives in another repository, so its list is kept here.
STANDARD_RULES="S01 S02 S03 S04 S05 S06 S07 S10 S11 S12 S20 S21 S22 S23 S24 S25 S26 S27 S28 S30 S31 S32 S33 S34 S35 S36 S40 S41 S42 S43 S44 S45 S46
  S50 S51 S52 S53 S54 S55 S60 S61 S62 S63 S70 S71 S72 S80 S81 S82 S83 S84 S85 S88 S89 S90 S91 S92 S93 S94 S95"
# The rules this file checks, each with a test named after it.
CHECKED_RULES="S01 S02 S03 S04 S05 S07 S10 S11 S20 S50 S51 S55 S80 S81 S90 S91"

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
}

# scripts / libs: the files under test.
scripts() { ls "${ROOT}"/scripts/*.sh; }
libs() { ls "${ROOT}"/scripts/lib/*.sh; }
rel() { printf '%s' "${1#"${ROOT}"/}"; }
# stem FILE: the script's name without directory and .sh, as tests/header.bash wants it.
stem() { basename "$1" .sh; }
# excused FILE RULE: FILE carries a `# standard ... RULE ...: reason` comment (S91).
excused() { grep -qE "^[[:space:]]*# standard (S[0-9]+, )*$2(, S[0-9]+)*: ." "$1"; }
# code_lines FILE: the lines of FILE that are not comments.
code_lines() { grep -vE '^[[:space:]]*#' "$1" || true; }
# has_code_line FILE PATTERN: a code line of FILE matches PATTERN (no early exit, so no SIGPIPE for the writer).
has_code_line() { code_lines "$1" | grep -E -- "$2" >/dev/null; }
# ci_only FILE: a CI-only script (area word ci: only a workflow, or another ci script, calls it).
ci_only() { [[ "$(basename "$1")" == ci-* ]]; }

@test "S01: every script starts with #!/usr/bin/env bash and is executable (the skeleton is a template: mode 644); a library has no shebang and starts with # shellcheck shell=bash" {
  local f bad=""
  for f in $(scripts); do
    excused "${f}" S01 && continue
    [ "$(head -n 1 "${f}")" = '#!/usr/bin/env bash' ] || bad+="$(rel "${f}"): the first line is not #!/usr/bin/env bash"$'\n'
    if [[ "$(basename "${f}")" == scripts-skeleton.sh ]]; then
      [ ! -x "${f}" ] || bad+="$(rel "${f}"): the skeleton is a template to copy, not a script to run: mode 644"$'\n'
    else
      [ -x "${f}" ] || bad+="$(rel "${f}"): not executable"$'\n'
    fi
  done
  for f in $(libs); do
    excused "${f}" S01 && continue
    head -n 1 "${f}" | grep -q '^# shellcheck shell=bash' || bad+="$(rel "${f}"): a library starts with # shellcheck shell=bash and has no shebang"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S02: every script has a header: a purpose sentence, then Usage:, Env: and Exit codes: (the library names its variables too)" {
  local f n first bad=""
  for f in $(scripts); do
    excused "${f}" S02 && continue
    n="$(stem "${f}")"
    first="$(header "${n}" | head -n 1)"
    [[ "${first}" =~ ^[A-Z] && "${first}" != Usage:* && "${first}" != Env:* ]] || bad+="${n}: the header starts with no purpose sentence"$'\n'
    header "${n}" | grep -q '^Usage: ' || bad+="${n}: no Usage: line"$'\n'
    [ -n "$(section "${n}" 'Env: ')" ] || bad+="${n}: no Env: line"$'\n'
    [ -n "$(section "${n}" 'Exit codes: ')" ] || bad+="${n}: no Exit codes: line"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S03: every script sets set -Eeuo pipefail (lib_init does it for a script that sources the library), or says why in a standard S03 comment" {
  local f bad=""
  for f in $(scripts); do
    excused "${f}" S03 && continue
    grep -qx 'set -Eeuo pipefail' "${f}" || grep -qx 'lib_init' "${f}" || bad+="$(rel "${f}"): no set -Eeuo pipefail and no lib_init"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S04: scripts source only a library of scripts/lib/, by a path relative to themselves, never another script; a library has a double-source guard or says why" {
  local f l bad="" hits
  for f in $(scripts); do
    excused "${f}" S04 && continue
    hits="$(code_lines "${f}" | grep -E '^[[:space:]]*(source|\.)[[:space:]]' || true)"
    while IFS= read -r l; do
      [ -n "${l}" ] || continue
      [[ "${l}" =~ ^(source|\.)\ \"(\$\{here\}|\$\(dirname\ \"\$\{BASH_SOURCE\[0\]\}\"\))/lib/(common|redaction)\.sh\"$ ]] || bad+="$(rel "${f}"): ${l}"$'\n'
    done <<<"${hits}"
  done
  for f in $(libs); do
    excused "${f}" S04 && continue
    grep -qE '_LOADED' "${f}" || bad+="$(rel "${f}"): no double-source guard and no standard S04 comment"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S05: a library says it is a library when run (exit 2; -h exits 0) unless a standard S05 comment says why; lib_init refuses bash older than 4.4 with exit 2 (the version is stubbed)" {
  local f
  for f in $(libs); do
    excused "${f}" S05 && continue
    run --separate-stderr bash "${f}"
    [ "${status}" -eq 2 ] || { echo "$(rel "${f}"): exit ${status}"; false; }
    [[ "${stderr}" == *"library"* ]] || { echo "$(rel "${f}"): ${stderr}"; false; }
    run --separate-stderr bash "${f}" -h
    [ "${status}" -eq 0 ] || { echo "$(rel "${f}") -h: exit ${status}"; false; }
  done
  run --separate-stderr env -i PATH="${PATH}" bash -c 'source "$1"; _lib_bash_version() { echo 4.3.0; }; lib_init' _ "${ROOT}/scripts/lib/common.sh"
  [ "${status}" -eq 2 ]
  [[ "${stderr}" == *"bash 4.4 or newer is needed"* ]]
  run --separate-stderr env -i PATH="${PATH}" bash -c 'source "$1"; _lib_bash_version() { echo 4.4.0; }; lib_init; echo fine' _ "${ROOT}/scripts/lib/common.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = fine ]
}

@test "S07: no script that sources a library defines a function of the same name" {
  local f lib name bad="" defined
  for f in $(scripts); do
    excused "${f}" S07 && continue
    defined="$(code_lines "${f}" | grep -oE '^[[:space:]]*[a-z_][A-Za-z0-9_:]*\(\)' | tr -d ' ()' || true)"
    [ -n "${defined}" ] || continue
    for lib in common redaction; do
      grep -qE "^[[:space:]]*(source|\.)[[:space:]].*/lib/${lib}\.sh" "${f}" || { [ "${lib}" = redaction ] && grep -qE '/lib/common\.sh' "${f}"; } || continue
      for name in ${defined}; do
        grep -qE "^${name}\(\)" "${ROOT}/scripts/lib/${lib}.sh" && bad+="$(rel "${f}"): defines ${name}, a function of lib/${lib}.sh"$'\n'
      done
    done
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S10: every script handles -h and --help, or says why in a standard S10 comment" {
  local f bad=""
  for f in $(scripts); do
    excused "${f}" S10 && continue
    has_code_line "${f}" '-h \| --help' || bad+="$(rel "${f}"): no -h | --help case"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S11: every script people run takes -v|--verbose, and its Usage says so; the CI-only ci-*.sh scripts take just their documented arguments and -h" {
  local f n bad=""
  for f in $(scripts); do
    excused "${f}" S11 && continue
    ci_only "${f}" && continue
    n="$(stem "${f}")"
    has_code_line "${f}" '-v \| --verbose' || bad+="${n}: no -v | --verbose case"$'\n'
    header "${n}" | grep -F -- '--verbose' >/dev/null || bad+="${n}: the header does not name --verbose"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S20: the library's output functions write nothing to stdout; every script declares its stdout in the header with exactly one stdout: line (data (...), for people (...) or none)" {
  local f n lines bad="" out
  out="$(env -i PATH="${PATH}" HOME="${BATS_TEST_TMPDIR}" bash -c '
    source "$1/scripts/lib/common.sh"
    info a; ok a; warn a; err a; step a; pass a; fail a; run true; INFRA_BANNER=plain run_banner t x; verbose_on; run_read true; summary 2>/dev/null || true
  ' _ "${ROOT}" 2>/dev/null || true)"
  [ -z "${out}" ] || { echo "the library wrote to stdout: ${out}"; false; }
  for f in $(scripts); do
    excused "${f}" S20 && continue
    n="$(stem "${f}")"
    lines="$(header "${n}" | grep -E '^stdout: ' || true)"
    if [ -z "${lines}" ]; then
      bad+="${n}: no 'stdout:' line in the header"$'\n'
    elif [[ "${lines}" == *$'\n'* ]]; then
      bad+="${n}: more than one 'stdout:' line in the header"$'\n'
    elif ! [[ "${lines}" =~ ^stdout:\ (data\ \(.+|for\ people\ \(.+|none|none\ \(.+)$ ]]; then
      bad+="${n}: '${lines}' is not 'stdout: data (...)', 'stdout: for people (...)' or 'stdout: none'"$'\n'
    fi
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S50: every script prints the failing command on an error: it calls lib_init (the library's ERR trap) or sets its own ERR trap, or says why in a standard S50 comment" {
  local f bad=""
  for f in $(scripts); do
    excused "${f}" S50 && continue
    grep -qx 'lib_init' "${f}" || has_code_line "${f}" '^[[:space:]]*trap .* ERR' || bad+="$(rel "${f}"): no lib_init and no ERR trap"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S51: no script sets an EXIT, INT, TERM or HUP trap of its own (it registers a path with cleanup_add), and only common.sh sets traps in a library, unless a standard S51 comment says why" {
  local f bad="" hits
  for f in $(scripts) $(libs); do
    excused "${f}" S51 && continue
    [[ "${f}" == */scripts/lib/common.sh ]] && continue
    hits="$(code_lines "${f}" | grep -E '^[[:space:]]*trap[[:space:]]' | grep -E '[[:space:]](EXIT|INT|TERM|HUP)([[:space:]]|$)' || true)"
    [ -z "${hits}" ] || bad+="$(rel "${f}"): ${hits//$'\n'/ | }"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S55: the exit codes a header lists are 0, a code of the standard (1 2 3 124 127 129 130 143) or an own code from 4 to 123, and 0 is listed" {
  local f n sec c listed bad=""
  for f in $(scripts); do
    excused "${f}" S55 && continue
    n="$(stem "${f}")"
    sec="$(section "${n}" 'Exit codes: ')"
    has_code "${sec}" 0 || bad+="${n}: Exit codes: lists no 0"$'\n'
    listed="$(grep -oP '(?<=^|: |; |, |\. )[0-9]+(?=[ ,;]|$)' <<<"${sec}" | sort -un)"
    for c in ${listed}; do
      case "${c}" in
        0 | 1 | 2 | 3 | 124 | 127 | 129 | 130 | 143) ;;
        *) { [ "${c}" -ge 4 ] && [ "${c}" -le 123 ]; } || bad+="${n}: Exit codes: lists ${c}, which is neither a code of the standard nor an own code from 4 to 123"$'\n' ;;
      esac
    done
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S80: .shellcheckrc enables require-variable-braces and check-unassigned-uppercase, and make scripts-lint runs shellcheck over every script, library and bats file" {
  grep -qx 'enable=require-variable-braces' "${ROOT}/.shellcheckrc"
  grep -qx 'enable=check-unassigned-uppercase' "${ROOT}/.shellcheckrc"
  grep -qE '^	@shellcheck scripts/\*\.sh scripts/lib/\*\.sh tests/\*\.bats$' "${ROOT}/Makefile"
  grep -qE 'make [a-z -]*scripts-lint' "${ROOT}/.github/workflows/ci.yml"
}

@test "S81: shfmt -i 2 -ci runs over every script and library, and .editorconfig agrees" {
  local size sec
  grep -qE '^	@shfmt -d -i 2 -ci scripts/\*\.sh scripts/lib/\*\.sh$' "${ROOT}/Makefile"
  size=2
  sec="$(awk '/^\[\*\.\{sh,bash\}\]$/ { f = 1; next } /^\[/ { f = 0 } f' "${ROOT}/.editorconfig")"
  grep -qx 'indent_style = space' <<<"${sec}"
  grep -qx "indent_size = ${size}" <<<"${sec}"
  grep -qx 'switch_case_indent = true' <<<"${sec}"
}

@test "S90: every rule this file claims has a test named after it, and every claimed rule is a rule of the standard" {
  local r bad=""
  for r in ${CHECKED_RULES}; do
    grep -qE "^@test \"${r}: " "${BATS_TEST_FILENAME}" || bad+="${r}: no test named after it"$'\n'
    [[ " ${STANDARD_RULES//$'\n'/ } " == *" ${r} "* ]] || bad+="${r}: not a rule of the standard"$'\n'
  done
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}

@test "S91: every '# standard Sxx:' comment names rules of the standard and gives a reason; the count per rule is printed" {
  local f line ids id total=0 bad="" counts="" r
  declare -A n=()
  for f in $(scripts) $(libs); do
    while IFS= read -r line; do
      [ -n "${line}" ] || continue
      if ! [[ "${line}" =~ ^[[:space:]]*#\ standard\ (S[0-9]{2}(,\ S[0-9]{2})*):\ [^\ ].{7,} ]]; then
        bad+="$(rel "${f}"): a deviation comment needs rules and a reason: ${line}"$'\n'
        continue
      fi
      total=$((total + 1))
      ids="${BASH_REMATCH[1]//,/ }"
      for id in ${ids}; do
        [[ " ${STANDARD_RULES//$'\n'/ } " == *" ${id} "* ]] || bad+="$(rel "${f}"): ${id} is not a rule of the standard"$'\n'
        n[${id}]=$((${n[${id}]:-0} + 1))
      done
    done < <(grep -E '^[[:space:]]*# standard ' "${f}" || true)
  done
  for r in $(printf '%s\n' "${!n[@]}" | sort); do counts+="${counts:+, }${r} ×${n[${r}]}"; done
  echo "# S91: ${total} deviation comments (${counts})" >&3
  [ -z "${bad}" ] || { printf '%s' "${bad}"; false; }
}
