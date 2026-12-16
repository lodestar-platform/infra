#!/usr/bin/env bash
# The names gate: report the names that break NAMING.md, from the tracked files (git ls-files); no gh, no network.
#
# Usage: scripts/names.sh check [--report] [-v|--verbose]     (make names-check, V=1 make names-check)
#        scripts/names.sh -h | --help                         (this text on stdout, exit 0)
#   check          list the violations; exit 1 on any (and on a stale or malformed exception)
#   --report       list the violations and exit 0 (report-only until the rename PRs land); a stale or malformed
#                  exception still exits 1
#   -v, --verbose  print each git read as a ▷ line on stderr (INFRA_VERBOSE=1); the arguments are repository names and
#                  patterns, never secrets
# Env: INFRA_VERBOSE (1 or 0), INFRA_ASCII (1: the ▷ line starts with <), HOME (shown as ~/ in the ▷ lines).
# Exit codes: 0 done (or --report); 1 a violation (without --report) or a bad exception; 2 misuse, or NAMING.md missing
# or without its `Area words:` line; 127 git, awk, sed or sha256sum missing. INT, TERM and HUP end it by the signal.
#
# stdout: data (one `names: <RULE> <subject>: <why>` line per violation, then the `names: N violations` count line; all
# else on stderr). The subject is a path or `path:name`, never a line number.
# Rules (NAMING.md): N3.3, N3.4, N3.6 and N3.8 (environment variables), N4.1, N4.3 and N4.5 (make targets, script
# names), N5.2, N5.3, N5.5 and N5.6 (shell), N6.2, N6.3, N6.6 and N6.9 (OpenTofu), N8.2 (workflow job ids), N17 (the
# shared part's checksum). tools/naming-exceptions.txt holds one `<RULE> <subject-glob>  # <reason>` per line; blank
# lines and lines starting with # are allowed.
# Examples: scripts/names.sh check --report; scripts/names.sh check
#
# standard S03: -E is not set: there is no ERR trap (S50) for it to carry into functions; -euo pipefail is.
# standard S04, S95: standalone: it is copied alone into test repositories, so it sources no library and has its own
#   minimal --verbose.
# standard S31: NAMING.md is checked with die (exit 2, a refusal), not need_file (exit 1): no library.
# standard S50, S51: no ERR trap, no traps and no cleanup registry: it writes no file and starts nothing that outlives
#   it.
set -euo pipefail

usage() { awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }
die() {
  printf 'names.sh: %s\n' "$1" >&2
  exit "${2:-1}"
}
fail() { printf 'names.sh: %s\n' "$*" >&2; }

# S95 (standalone: this script is copied alone into test repositories, so it does not source the library). A saved copy of stderr, so a call's 2>/dev/null keeps the line.
verbose=0 vfd=2 vsym='▷'
case "${INFRA_VERBOSE:-}" in
  1 | true | yes | on) verbose=1 ;;
  0 | false | no | off | '') ;;
  *) die "INFRA_VERBOSE=${INFRA_VERBOSE}: use 1 or 0" 2 ;;
esac
[[ "${INFRA_ASCII:-}" != 1 ]] || vsym='<'
vroot="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/"
# shellcheck disable=SC2088 # a literal ~/ for display
vtilde='~/'
# run_read CMD...: print "▷ CMD..." (%q-quoted; the repository as a relative path and $HOME as ~/, S93) when verbose, then run it.
run_read() {
  local s
  if [[ "${verbose}" != 0 ]]; then
    s="$(printf '%q ' "$@")"
    s="${s% }"
    s="${s//"${vroot}"/}"
    [[ -z "${HOME:-}" ]] || s="${s//"${HOME}/"/"${vtilde}"}"
    printf '%s %s\n' "${vsym}" "${s}" >&"${vfd}"
  fi
  "$@"
}

report_only=0 verb=""
for arg in "$@"; do
  case "${arg}" in
    -h | --help)
      usage
      exit 0
      ;;
    --report) report_only=1 ;;
    -v | --verbose) verbose=1 ;;
    check) verb=check ;;
    *)
      usage >&2
      die "unexpected argument: ${arg}" 2
      ;;
  esac
done
[[ "${verb}" == check ]] || {
  usage >&2
  die "the verb check is required" 2
}
[[ "${verbose}" == 0 ]] || exec {vfd}>&2
for c in git awk sed sha256sum; do command -v "${c}" >/dev/null || die "${c} not found" 127; done

cd "$(run_read git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
EXC_FILE="tools/naming-exceptions.txt"
NAMING="NAMING.md"
[[ -f "${NAMING}" ]] || die "${NAMING} is missing: the gate reads the convention from it" 2

# --- the violations: rule, subject, why (one entry per rule and subject) ------------------------------------------------------------
viol_rules=() viol_subjects=() viol_whys=()
declare -A SEEN=()
viol() {
  [[ -z "${SEEN["$1|$2"]:-}" ]] || return 0
  SEEN["$1|$2"]=1
  viol_rules+=("$1") viol_subjects+=("$2") viol_whys+=("$3")
}

# awk that skips here-document bodies, shared by the code scans (POSIX awk: it also runs on mawk).
read -r -d '' AWKLIB <<'AWK' || true
function skiphd(   t, s) {
  if (hd != "") {
    t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t)
    if (t == hd) hd = ""
    return 1
  }
  if (match($0, /(^|[^<])<<-?[ \t]*["']?[A-Za-z_][A-Za-z0-9_]*/)) {
    s = substr($0, RSTART, RLENGTH)
    sub(/^.?<<-?[ \t]*["']?/, "", s)
    hd = s
  }
  return 0
}
function blank(s,   out, q, c, e, body) {
  out = ""
  while (length(s) > 0) {
    c = substr(s, 1, 1)
    if (c == "\"" || c == "'") {
      e = index(substr(s, 2), c)
      if (e == 0) { out = out s; break }
      body = substr(s, 2, e - 1)
      if (index(body, "$") > 0) out = out c body c; else out = out c c
      s = substr(s, e + 2)
    } else { out = out c; s = substr(s, 2) }
  }
  return out
}
AWK

mapfile -d '' -t FILES < <(run_read git ls-files -z)
SH_FILES=() TF_FILES=() WF_FILES=() LIB_FILES=()
for f in "${FILES[@]}"; do
  [[ -f "${f}" ]] || continue
  case "${f}" in
    scripts/lib/*.sh | scripts/lib-*.sh) LIB_FILES+=("${f}") ;;
    scripts/*.sh) SH_FILES+=("${f}") ;;
    modules/*.tf | envs/*.tf | bootstrap/*.tf | github/*.tf) TF_FILES+=("${f}") ;;
    .github/workflows/*.yml | .github/workflows/*.yaml) WF_FILES+=("${f}") ;;
  esac
done

# --- the area words come from NAMING.md (the one source) ---
# The line `Area words: a, b, c` of "This repository": the only first segments of make targets and script names.
AREA_LINE="$(grep -m1 '^Area words:' "${NAMING}" || true)"
[[ -n "${AREA_LINE}" ]] || die "${NAMING} has no 'Area words:' line: the gate reads the areas from it" 2
AREAS=" $(sed -e 's/^Area words:[[:space:]]*//' -e 's/\.[[:space:]]*$//' -e 's/[[:space:],]\+/ /g' <<<"${AREA_LINE}") "

# --- N4.1, N4.3: make targets and script names ------------------------------------------------------------------------------------
# A target is <area>-<verb>[-<variant>] with its area from the area words; the whole-system verbs stand alone.
# A script's file stem (scripts/*.sh) follows the same first-segment rule.
BARE=" help tools up down start stop check status plan apply render fmt lint test "
check_make() {
  [[ -f Makefile ]] || return 0
  local t
  declare -A phony=() helprow=()
  while IFS= read -r t; do phony["${t}"]=1; done < <(awk '/^\.PHONY[ \t]*:/ { s = $0; sub(/^[^:]*:/, "", s); n = split(s, a, /[ \t]+/); for (i = 1; i <= n; i++) if (a[i] != "") print a[i] }' Makefile)
  # the help rows: `  <target> "<text>"` lines of the help recipe
  while IFS= read -r t; do helprow["${t}"]=1; done < <(sed -n -E 's/^[ \t]+([a-z][a-z0-9-]*) "[^"]*"[ \t]*\\?$/\1/p' Makefile)
  while IFS= read -r t; do
    [[ -n "${t}" && "${t}" != .* ]] || continue
    if [[ ! "${t}" =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]]; then
      viol N4.1 "Makefile:${t}" "a make target is lowercase kebab-case"
    elif [[ "${t}" == test-* ]]; then
      viol N4.3 "Makefile:${t}" "one suite's test target is <suite>-test, not test-<suite>"
    elif [[ "${t}" != *-* ]]; then
      [[ "${BARE}" == *" ${t} "* ]] || viol N4.1 "Makefile:${t}" "a bare target is a whole-system verb (up, down, start, stop, check, status, plan, apply, render, fmt, lint, test, help, tools); use <area>-<verb>"
    else
      [[ "${AREAS}" == *" ${t%%-*} "* ]] || viol N4.1 "Makefile:${t}" "'${t%%-*}' is not an area word of NAMING.md"
    fi
    [[ -n "${phony["${t}"]:-}" ]] || viol N4.5 "Makefile:${t}" "every target is .PHONY unless it makes a file"
    [[ -n "${helprow["${t}"]:-}" || "${t}" == help ]] || viol N4.5 "Makefile:${t}" "every target a person runs has a help line"
  done < <(awk '
    /^\.PHONY[ \t]*:/ { s = $0; sub(/^[^:]*:/, "", s); n = split(s, a, /[ \t]+/); for (i = 1; i <= n; i++) if (a[i] != "") print a[i]; next }
    /^[A-Za-z0-9_.%-]+([ \t]+[A-Za-z0-9_.%-]+)*[ \t]*:([^=]|$)/ { s = $0; sub(/:.*/, "", s); n = split(s, a, /[ \t]+/); for (i = 1; i <= n; i++) if (a[i] != "") print a[i] }
  ' Makefile | sort -u)
}
check_script_names() {
  local f stem
  for f in "${SH_FILES[@]}"; do
    stem="${f##*/}"
    stem="${stem%.sh}"
    if [[ "${stem}" != *-* && "${BARE}" == *" ${stem} "* ]]; then continue; fi
    [[ "${AREAS}" == *" ${stem%%-*} "* ]] || viol N4.1 "${f}" "'${stem%%-*}' is not an area word of NAMING.md (nor a whole-system verb)"
  done
}

# --- N8.2: workflows --------------------------------------------------------------------------------------------------------------
check_workflows() {
  local f base job name
  for f in "${WF_FILES[@]}"; do
    base="${f##*/}"
    [[ "${base%.*}" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || viol N8.2 "${f}" "a workflow file name is lowercase kebab-case"
    while IFS=$'\t' read -r job name; do
      [[ "${job}" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || viol N8.2 "${f}:${job}" "a job id is lowercase kebab-case"
      if [[ "${job}" == ci-ok && "${name}" != "CI OK" ]]; then viol N8.2 "${f}:${job}" "the aggregate job ci-ok is named \"CI OK\""; fi
    done < <(awk '
      /^jobs:/ { on = 1; next }
      on && /^[^ \t#]/ { on = 0 }
      on && /^  [A-Za-z0-9_-]+:/ { if (j != "") print j "\t" nm; j = $1; sub(/:$/, "", j); nm = "" }
      on && j != "" && /^    name:/ { nm = $0; sub(/^    name:[ \t]*/, "", nm); gsub(/^["'"'"']|["'"'"']$/, "", nm) }
      END { if (j != "") print j "\t" nm }
    ' "${f}")
    if [[ "${base}" == ci.yml ]] && ! grep -q '^  ci-ok:' "${f}"; then viol N8.2 "${f}:ci-ok" "the workflow has no aggregate job ci-ok"; fi
  done
}

# --- N3.3, N3.4, N3.6, N3.8: environment variables we assign --------------------------------------------------------------------------------------
# N3.3's reserved prefixes: read from the rule's cell in NAMING.md (one source).
RESERVED=" $(awk -F'|' '/^\| N3\.3 /{ s = $3; while (match(s, /`[A-Z_]+`/)) { printf "%s ", substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) } }' "${NAMING}")"
# The names a tool or platform documents (N3.2): each may be assigned. One line of source each.
# shellcheck disable=SC2034 # read through compgen-style globbing in tool_name
read -r -d '' TOOL_NAMES <<'EOS' || true
KUBECONFIG GOOGLE_APPLICATION_CREDENTIALS CLOUDSDK_* GOOGLE_*
TFLINT_PLUGIN_DIR PRE_COMMIT_HOME TF_ENCRYPTION
UV_PYTHON_BIN_DIR
TF_VAR_* TF_DATA_DIR TF_IN_AUTOMATION TF_INPUT TF_CLI_ARGS* TF_LOG* TF_PLUGIN_CACHE_DIR TF_CLI_CONFIG_FILE TF_ENCRYPTION
OS_*
GH_TOKEN GH_REPO GITHUB_TOKEN GITHUB_OUTPUT GITHUB_ENV GITHUB_PATH GITHUB_STEP_SUMMARY GITHUB_EVENT_NAME RUNNER_TEMP
BATS_TEST_TIMEOUT BATS_LIB_PATH
XDG_RUNTIME_DIR XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME
LC_ALL LC_CTYPE LC_MESSAGES
AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_DEFAULT_REGION AWS_REGION AWS_ENDPOINT_URL AWS_EC2_METADATA_DISABLED
PATH HOME USER SHELL TERM TZ LANG TMPDIR PWD EDITOR IFS CI NO_COLOR DRY_RUN
EOS
# tool_name NAME: 0 when NAME is one the tools or the system define (sources: OpenTofu, OpenStack, Talos, kubectl, GitHub Actions, bats, the XDG
# base directory specification, the AWS CLI, uv, POSIX), or the two shared bare names of NAMING.md N3.4 (DRY_RUN, NO_COLOR).
tool_name() {
  local g
  # shellcheck disable=SC2086 # the list is words and globs on purpose
  for g in ${TOOL_NAMES}; do
    # shellcheck disable=SC2053 # the glob on the right is the point
    [[ "$1" != ${g} ]] || return 0
  done
  return 1
}
check_env() {
  local f name kind rule p
  local -a envfiles=("${SH_FILES[@]}" "${WF_FILES[@]}")
  [[ ! -f Makefile ]] || envfiles+=(Makefile)
  for f in "${envfiles[@]}"; do
    while IFS=$'\t' read -r name kind; do
      [[ -n "${name}" ]] || continue
      tool_name "${name}" && continue
      rule=""
      for p in ${RESERVED}; do
        if [[ "${name}" == "${p}"* ]]; then rule=N3.3; fi
      done
      if [[ "${rule}" == N3.3 ]]; then
        viol N3.3 "${f}:${name}" "${name} sits under a prefix a tool reserves and is not one of that tool's documented names"
        continue
      fi
      # N3.4's scope: a name of ours. A one-command prefix on a tool (plumbing for that call) and a workflow env name no script reads are out of it
      [[ "${kind}" != inline-tool ]] || continue
      if [[ "${kind}" == env ]] && ! run_read git grep -q -E -e "\\\$\{?${name}([^A-Za-z0-9_]|\$)" -- scripts; then continue; fi
      env_name_rules "${f}" "${name}" "${kind}"
    done < <(env_names "${f}" | sort -u)
  done
}
# env_name_rules FILE NAME KIND: the rules for one environment name of ours (N1 "Not" names, N3.8, N3.6, N3.4). KIND num: a read whose default is a whole number.
env_name_rules() {
  local f="$1" name="$2" kind="$3"
  [[ "${name}" != *_TIMEOUT ]] || viol N3.8 "${f}:${name}" "a duration names its unit: ${name}_SECONDS"
  if [[ "${kind}" == num && ! "${name}" =~ _(SECONDS|DAYS|GIB|MIB|PERCENT|TRIES|COUNT|ENABLED)$ ]]; then
    viol N3.8 "${f}:${name}" "a number names its unit: ${name} ends in _SECONDS, _DAYS, _GIB, _MIB, _PERCENT, _TRIES or _COUNT"
  fi
  if [[ "${name#INFRA_}" =~ ^(ENABLE|DISABLE)_ || "${name}" =~ _(ENABLE|ON)$ ]]; then
    viol N3.6 "${f}:${name}" "a boolean name is positive: <FEATURE>_ENABLED, not ENABLE_, DISABLE_, _ENABLE or _ON"
  fi
  if [[ "${name}" != INFRA_* && "${name}" != STUB_* ]]; then
    viol N3.4 "${f}:${name}" "an environment variable of ours starts INFRA_ (the proposed run-wide prefix, NAMING.md) (or is DRY_RUN, NO_COLOR or STUB_*)"
  fi
}
# check_reads: N3.4 and N3.8 on the names a script READS from the environment: ${NAME:-x}, ${NAME-x}, ${NAME:?x}, ${NAME:+x}, ${NAME:=x} and
# [[ -n|-z "${NAME}" ]], of an UPPER name that neither the file nor lib-*.sh assigns (a name that is only defaulted from itself is a read).
# The names a tool or platform defines (N3.2) are skipped.
check_reads() {
  local f name kind
  declare -A mine=()
  for f in "${SH_FILES[@]}" "${LIB_FILES[@]}"; do
    mine=()
    while IFS= read -r name; do mine["${name}"]=1; done < <(env_assigned "${f}")
    while IFS=$'\t' read -r name kind; do
      [[ -n "${name}" && -z "${mine["${name}"]:-}" ]] || continue
      tool_name "${name}" && continue
      case "${name}" in GITHUB_* | TF_* | BATS_* | XDG_* | LC_* | OS_*) continue ;; esac
      env_name_rules "${f}" "${name}" "${kind}"
    done < <(env_reads "${f}" | sort -u)
  done
}
# env_reads FILE: `NAME<TAB>read` for each UPPER_SNAKE name the file reads with a default or test form, `NAME<TAB>num` when the default is a whole number.
env_reads() {
  awk "${AWKLIB}"'
    skiphd() { next }
    /^[ \t]*#/ { next }
    {
      t = $0
      while (match(t, /\$\{[A-Z][A-Z0-9_]*(:-|-|:\?|:\+|:=)/)) {
        u = substr(t, RSTART + 2, RLENGTH - 2); t = substr(t, RSTART + RLENGTH)
        nm = u; sub(/(:-|-|:\?|:\+|:=)$/, "", nm)
        k = (u ~ /[-=]$/ && t ~ /^[0-9]+\}/) ? "num" : "read"
        print nm "\t" k
      }
      t = $0
      while (match(t, /\[\[[ \t]+-[nz][ \t]+"\$\{[A-Z][A-Z0-9_]*\}"/)) {
        u = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH)
        sub(/^[^$]*\$\{/, "", u); sub(/\}".*$/, "", u)
        print u "\tread"
      }
    }
  ' "$1"
}
# env_assigned FILE: the UPPER_SNAKE names the file assigns (NAME=, NAME+=, local, declare, readonly, for, read), not counting NAME="${NAME:-x}" (a read).
env_assigned() {
  awk "${AWKLIB}"'
    skiphd() { next }
    /^[ \t]*#/ { next }
    {
      s = blank($0); t = s
      while (match(t, /(^|[^A-Za-z0-9_$\/.-])[A-Z][A-Z0-9_]*\+?=/)) {
        nm = substr(t, RSTART, RLENGTH); sub(/^[^A-Z]*/, "", nm); sub(/\+?=$/, "", nm)
        t = substr(t, RSTART + RLENGTH)
        if (index(t, "${" nm ":") == 0 && index(t, "${" nm "-") == 0 && index(t, "${" nm "}") == 0) print nm
      }
      if (s ~ /(^|[ \t;&|(])(local|declare|typeset|readonly|read)[ \t]/) {
        n = split(s, w, /[ \t;]+/)
        for (i = 1; i <= n; i++) { nm = w[i]; sub(/=.*/, "", nm); if (nm ~ /^[A-Z][A-Z0-9_]*$/) print nm }
      }
      if (match(s, /(^|[ \t;&|(])for[ \t]+[A-Z][A-Z0-9_]*[ \t]+in/)) { nm = substr(s, RSTART, RLENGTH); sub(/^[^A-Z]*/, "", nm); sub(/[ \t].*$/, "", nm); print nm }
    }
  ' "$1" | sort -u
}
# env_names FILE: the UPPER_SNAKE names the file exports, sets in front of a command, defaults with : "${NAME:=...}", or (a workflow) sets under env:.
env_names() {
  awk "${AWKLIB}"'
    function addexp(s,   nm) {
      # export NAME NAME=value ...
      while (1) {
        sub(/^[ \t]+/, "", s)
        if (!match(s, /^[A-Za-z_][A-Za-z0-9_]*/)) break
        nm = substr(s, RSTART, RLENGTH); s = substr(s, RLENGTH + 1)
        if (nm ~ /^[A-Z][A-Z0-9_]*$/) print nm "\texport"
        if (substr(s, 1, 1) == "=") { s = skipval(substr(s, 2)) }
        else if (s != "" && substr(s, 1, 1) !~ /[ \t]/) break
      }
    }
    function skipval(s) {
      if (match(s, /^"[^"]*"/) || match(s, /^'"'"'[^'"'"']*'"'"'/) || match(s, /^\$\([^)]*\)/) || match(s, /^[^ \t;&|()]*/)) return substr(s, RLENGTH + 1)
      return s
    }
    function chain(s,   names, n, i, nm, k) {
      n = 0
      while (match(s, /^[ \t]*[A-Z_][A-Z0-9_]*=/)) {
        nm = substr(s, RSTART, RLENGTH); gsub(/[ \t=]/, "", nm); names[++n] = nm
        s = skipval(substr(s, RLENGTH + 1))
      }
      if (n > 0 && s ~ /^[ \t]+[^ \t;&|)#]/) {
        # a command of ours (a script in scripts/) makes the prefix an interface between scripts; a tool makes it plumbing for that call
        k = (s ~ /^[ \t]+"?([^ \t]*\/)?scripts\//) ? "inline-ours" : "inline-tool"
        for (i = 1; i <= n; i++) print names[i] "\t" k
      }
    }
    skiphd() { next }
    /^[ \t]*#/ { next }
    FILENAME ~ /\.ya?ml$/ {
      ind = match($0, /[^ ]/) - 1
      if (envind >= 0 && $0 !~ /^[ \t]*$/ && ind <= envind) envind = -1
      if (envind >= 0 && match($0, /^[ \t]+[A-Z][A-Z0-9_]*:/)) { nm = substr($0, RSTART, RLENGTH); gsub(/[ \t:]/, "", nm); print nm "\tenv" }
      if ($0 ~ /^[ \t]*env:[ \t]*$/) envind = ind
    }
    BEGIN { envind = -1 }
    {
      s = $0
      if (FILENAME == "Makefile") s = blank(s) # text in quotes (the help lines) is not a statement
      if (FILENAME == "Makefile") { sub(/^\t[@+-]*/, "", s) }
      # Makefile: NAME ?= value
      if (FILENAME == "Makefile" && match(s, /^[A-Z][A-Z0-9_]*[ \t]*\?=/)) { nm = substr(s, RSTART, RLENGTH); gsub(/[ \t?=]/, "", nm); print nm "\texport" }
      # export NAME=...
      t = s
      while (match(t, /(^|[ \t;&|(]|\$\()export[ \t]+/)) { t = substr(t, RSTART + RLENGTH); addexp(t) }
      # NAME=value cmd, at the start of a statement
      t = s
      sub(/^[ \t]*(- )?(run:[ \t]*)?/, "", t)
      chain(t)
      t = s
      while (match(t, /(&&|\|\||[;|(]|\$\(|then|do)[ \t]*[A-Z_][A-Z0-9_]*=/)) { u = substr(t, RSTART, RLENGTH); sub(/^(&&|\|\||[;|(]|\$\(|then|do)/, "", u); t = substr(t, RSTART + RLENGTH - length(u)); chain(t); t = substr(t, 2) }
      # : "${NAME:=default}"
      t = s
      if (match(t, /^[ \t]*:[ \t]+"?\$\{[A-Z_][A-Z0-9_]*:=/)) { u = substr(t, RSTART, RLENGTH); sub(/^[^{]*\{/, "", u); sub(/:=$/, "", u); print u "\tdefault" }
    }
  ' "$1"
}

# --- N5.2, N5.3, N5.5, N5.6: shell functions and variables ---------------------------------------------------------------------------------
# shell_assigns FILE: `NAME<TAB>bare` for each UPPER_SNAKE assignment at the start of a statement (NAME= or NAME+=, no command after it: not a
# one-command prefix) and `NAME<TAB>readonly` for readonly NAME=. local, export and declare statements are not read.
shell_assigns() {
  awk "${AWKLIB}"'
    function skipval(s) {
      if (match(s, /^"[^"]*"/) || match(s, /^'"'"'[^'"'"']*'"'"'/) || match(s, /^\$\([^)]*\)/) || match(s, /^[^ \t;&|()]*/)) return substr(s, RLENGTH + 1)
      return s
    }
    skiphd() { next }
    /^[ \t]*#/ { next }
    {
      s = $0
      if (match(s, /^[ \t]*readonly[ \t]+[A-Z][A-Z0-9_]*=/)) { nm = substr(s, RSTART, RLENGTH); sub(/^[ \t]*readonly[ \t]+/, "", nm); sub(/=$/, "", nm); print nm "\treadonly"; next }
      if (match(s, /^[ \t]*[A-Z][A-Z0-9_]*\+?=/)) {
        nm = substr(s, RSTART, RLENGTH); t = substr(s, RSTART + RLENGTH)
        sub(/^[ \t]+/, "", nm); sub(/\+?=$/, "", nm)
        t = skipval(t)
        if (t ~ /^[ \t]+[^ \t;&|)#]/) next
        print nm "\tbare"
      }
    }
  ' "$1"
}
check_shell() {
  local f fn lib name kind n
  declare -A count=() seen_var=()
  for f in "${SH_FILES[@]}" "${LIB_FILES[@]}"; do
    lib=""
    if [[ "${f}" == scripts/lib/*.sh && "${f}" != scripts/lib/common.sh || "${f}" == scripts/lib-*.sh ]]; then
      lib="${f##*/}"
      lib="${lib%.sh}"
      lib="${lib#lib-}"
      lib="${lib//-/_}"
    fi
    while IFS= read -r fn; do
      [[ -n "${fn}" ]] || continue
      if [[ -z "${lib}" ]] && ! [[ "${fn}" =~ ^_?[a-z][a-z0-9_]*$ ]]; then
        viol N5.2 "${f}:${fn}" "a function is snake_case (^_?[a-z][a-z0-9_]*\$), not ${fn}"
      fi
      if [[ -n "${lib}" && "${fn}" != "${lib}::"* && "${fn}" != "_${lib}::"* ]]; then
        viol N5.3 "${f}:${fn}" "a function of ${f} is ${lib}::<name> (public) or _${lib}::<name> (private)"
      fi
    done < <(awk "${AWKLIB}"'
      skiphd() { next }
      /^[ \t]*#/ { next }
      match($0, /^[ \t]*(function[ \t]+)?[A-Za-z_][A-Za-z0-9_:]*[ \t]*\(\)/) { s = substr($0, RSTART, RLENGTH); sub(/^[ \t]*(function[ \t]+)?/, "", s); sub(/[ \t]*\(\)$/, "", s); print s }
    ' "${f}")
    # N5.6: every long option in a case pattern (`--name)`, `-h | --name=*)`) is kebab-case.
    while IFS= read -r name; do
      [[ -n "${name}" ]] || continue
      [[ "${name}" =~ ^--[a-z0-9]+(-[a-z0-9]+)*$ ]] || viol N5.6 "${f}:${name}" "a long option is kebab-case (--[a-z0-9]+(-[a-z0-9]+)*), not ${name}"
    done < <(awk "${AWKLIB}"'skiphd() { next } /^[ \t]*#/ { next }
      /^[ \t]*-[^ \t)]*([ \t]*\|[ \t]*-[^ \t)|]*)*[ \t]*\)/ {
        s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t]*\).*$/, "", s); gsub(/[ \t]/, "", s)
        n = split(s, a, "|")
        for (i = 1; i <= n; i++) { o = a[i]; sub(/=.*$/, "", o); if (o ~ /^--/ && o != "--") print o }
      }' "${f}")
    count=() seen_var=()
    while IFS=$'\t' read -r name kind; do
      [[ -n "${name}" ]] || continue
      [[ "${kind}" != bare ]] || count["${name}"]=$((${count["${name}"]:-0} + 1))
      if [[ "${#name}" -le 2 ]]; then viol N5.5 "${f}:${name}" "no global of one or two letters: spell ${name} out"; fi
      [[ -z "${seen_var["${name}"]:-}" ]] || continue
      seen_var["${name}"]=1
    done < <(shell_assigns "${f}")
    for name in "${!count[@]}"; do
      n="${count["${name}"]}"
      [[ "${n}" -lt 2 ]] || viol N5.5 "${f}:${name}" "a global that changes is lower_snake (${name} is assigned ${n} times)"
    done
  done
}

# --- N6.2, N6.3, N6.6, N6.9: OpenTofu ---------------------------------------------------------------------------------------------
# tf_blocks FILE: `kind<TAB>type<TAB>name` for each resource, data, variable, output and module block (type is - but for resource and data).
tf_blocks() {
  awk '
    /^[ \t]*#|^[ \t]*\/\// { next }
    match($0, /^[ \t]*(resource|data)[ \t]+"[^"]+"[ \t]+"[^"]+"/) { s = substr($0, RSTART, RLENGTH); split(s, p, "\""); k = (s ~ /^[ \t]*data/) ? "data" : "resource"; print k "\t" p[2] "\t" p[4]; next }
    match($0, /^[ \t]*(variable|output|module)[ \t]+"[^"]+"/) { s = substr($0, RSTART, RLENGTH); split(s, p, "\""); k = s; sub(/^[ \t]*/, "", k); sub(/[ \t].*/, "", k); print k "\t-\t" p[2] }
  ' "$1"
}
check_tofu() {
  local f kind type name base dir last
  declare -A count=()
  local -a rows=()
  for f in "${TF_FILES[@]}"; do
    base="${f##*/}"
    dir="${f%/*}"
    [[ "${base}" != versions.tf ]] || viol N6.6 "${f}" "the terraform block lives in terraform.tf"
    while IFS=$'\t' read -r kind type name; do
      [[ -n "${name}" ]] || continue
      case "${kind}" in
        resource | data)
          count["${dir}|${kind}|${type}"]=$((${count["${dir}|${kind}|${type}"]:-0} + 1))
          rows+=("${f}"$'\t'"${dir}"$'\t'"${kind}"$'\t'"${type}"$'\t'"${name}")
          ;;
        variable)
          [[ "${name}" != *_timeout ]] || viol N3.8 "${f}:variable.${name}" "a duration names its unit: ${name}_seconds"
          [[ "${name}" != enable_* ]] || viol N6.3 "${f}:variable.${name}" "a boolean variable is <feature>_enabled, not enable_<feature>"
          [[ "${base}" == variables.tf ]] || viol N6.6 "${f}:variable.${name}" "a variable block lives in variables.tf"
          ;;
        output)
          [[ "${base}" == outputs.tf ]] || viol N6.6 "${f}:output.${name}" "an output block lives in outputs.tf"
          ;;
      esac
    done < <(tf_blocks "${f}")
  done
  # N6.2: `this` when the directory has one of that type; else a singular role noun that does not repeat the type
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r f dir kind type name <<<"${row}"
    last="${type##*_}"
    if [[ "${count["${dir}|${kind}|${type}"]}" -eq 1 ]]; then
      [[ "${name}" == this ]] || viol N6.2 "${f}:${kind}.${type}.${name}" "the only ${type} of ${dir} is named this, not ${name}"
    elif [[ "${name}" == this || "${name}" == "${last}" || "${name}" == "${type#*_}" ]]; then
      viol N6.2 "${f}:${kind}.${type}.${name}" "${dir} has several ${type}: a singular role noun that does not repeat the type, not ${name}"
    fi
  done
}
# check_tf_tests: N6.9. A test file is <root or module>.tftest.hcl: the directory path below modules/ (a module), the root's path with / written - (bootstrap,
# bootstrap-prod), or the suite directory's name under tests/ (envs-apps, envs-prod).
check_tf_tests() {
  local f base want
  for f in "${FILES[@]}"; do
    [[ "${f}" == *.tftest.hcl ]] || continue
    base="${f##*/}"
    case "${f}" in
      modules/*/tests/*) want="${f#modules/}" want="${want%%/*}" ;;
      tests/envs-*/*) want="${f#tests/}" want="${want%%/*}" ;;
      */tests/*) want="${f%%/tests/*}" want="${want//\//-}" ;;
      *) continue ;;
    esac
    [[ "${base}" == "${want}.tftest.hcl" ]] || viol N6.9 "${f}" "a test file is <root or module>.tftest.hcl: ${want}.tftest.hcl"
  done
}

# --- N17: the shared part of NAMING.md must match the checksum in its line 1 ------------------------------------------------------------
check_copy() {
  local line1 want got
  line1="$(head -n 1 "${NAMING}")"
  got="$(awk '$0 == "<!-- naming:shared:end -->" { on = 0 } on { print } $0 == "<!-- naming:shared:start -->" { on = 1 }' "${NAMING}" | sha256sum | cut -d' ' -f1)"
  if [[ "${line1}" =~ ^'<!-- lodestar-naming '[0-9]+\.[0-9]+\.[0-9]+' sha256='([0-9a-f]{64})' -->'$ ]]; then
    want="${BASH_REMATCH[1]}"
    [[ "${want}" == "${got}" ]] || viol N17 "${NAMING}" "NAMING.md's shared part was edited by hand; run make naming-sync"
  else
    viol N17 "${NAMING}" "NAMING.md's line 1 is not '<!-- lodestar-naming X.Y.Z sha256=<hex> -->' (the shared part's checksum); run make naming-sync"
  fi
}

# --- the exceptions ---------------------------------------------------------------------------------------------------------------
exc_rules=() exc_globs=() exc_lines=() exc_used=()
bad_exc=0
load_exceptions() {
  [[ -f "${EXC_FILE}" ]] || return 0
  local n=0 line rule glob
  local re='^([A-Za-z0-9.-]+)[[:space:]]+([^[:space:]#]+)[[:space:]]+#[[:space:]]*([^[:space:]].*)$'
  while IFS= read -r line || [[ -n "${line}" ]]; do
    n=$((n + 1))
    [[ "${line}" =~ ^[[:space:]]*(#.*)?$ ]] && continue
    if [[ "${line}" =~ ${re} ]]; then
      rule="${BASH_REMATCH[1]}" glob="${BASH_REMATCH[2]}"
      exc_rules+=("${rule}") exc_globs+=("${glob}") exc_lines+=("${n}") exc_used+=(0)
    else
      fail "${EXC_FILE}:${n}: malformed (want: <RULE> <subject-glob>  # <reason>)"
      bad_exc=$((bad_exc + 1))
    fi
  done <"${EXC_FILE}"
}

check_make
check_workflows
check_script_names
check_env
check_reads
check_shell
check_tofu
check_tf_tests
check_copy
load_exceptions

nviol=0 nexc=0
for i in "${!viol_rules[@]}"; do
  excepted=0
  for j in "${!exc_rules[@]}"; do
    # shellcheck disable=SC2053 # the exception's subject is a glob on purpose
    if [[ "${exc_rules[j]}" == "${viol_rules[i]}" && "${viol_subjects[i]}" == ${exc_globs[j]} ]]; then
      exc_used[j]=1
      excepted=1
    fi
  done
  if [[ "${excepted}" == 1 ]]; then
    nexc=$((nexc + 1))
  else
    nviol=$((nviol + 1))
    printf 'names: %s %s: %s\n' "${viol_rules[i]}" "${viol_subjects[i]}" "${viol_whys[i]}"
  fi
done
for j in "${!exc_rules[@]}"; do
  if [[ "${exc_used[j]}" == 0 ]]; then
    fail "${EXC_FILE}:${exc_lines[j]}: stale exception, ${exc_rules[j]} ${exc_globs[j]} matches no violation"
    bad_exc=$((bad_exc + 1))
  fi
done
mode="blocking"
[[ "${report_only}" == 0 ]] || mode="report only"
printf 'names: %s violations, %s excepted (%s)\n' "${nviol}" "${nexc}" "${mode}"
if [[ "${bad_exc}" -gt 0 ]]; then exit 1; fi
if [[ "${report_only}" == 0 && "${nviol}" -gt 0 ]]; then exit 1; fi
exit 0
