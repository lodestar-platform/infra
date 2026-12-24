# shellcheck shell=bash
# The library of the scripts people run by hand (not of the CI scripts, which never source it). Source it, then call lib_init:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"; lib_init
# It is a library: no usage, no -h, no exit code of its own. Functions here exit the sourcing script with 1 (a failure), 2 (a refusal or
# misuse) or 127 (a missing tool). Output goes to stderr only, so a script's stdout stays data. Colour only on a terminal.
# Port of orrery's scripts/lib/common.sh: the same names, arguments and meaning for what both have; no environments, paths, locks or logs.
#
# Provides: lib_init; info ok warn err die step pass fail summary run_banner; run run_read verbose_on dry is_on retry; need_cmd need_env need_file
# need_secret_file refuse_root; org_default; confirm_word; cleanup_add; usage_error usage_from_header; display_path.
# Environment: INFRA_ASCII=1 (ASCII symbols), INFRA_VERBOSE=1 (S95: print each read command as a masked ▷ line on stderr; V=1 make <target>), NO_COLOR, TERM, DRY_RUN (run only prints), INFRA_BANNER=box|plain|group|off, INFRA_SCRIPT (name shown),
# GITHUB_ACTIONS (annotations).
#
# standard S04, S05: no double-source guard and no refusal to run directly: sourcing only defines functions (and sources redaction.sh).
# standard S10: sourcing sets no strict mode; lib_init sets -Eeuo pipefail.
# standard S50: the ERR line prints the failing command's source text (never its expanded arguments), masked by redaction::redact.
# SIGPIPE: a pipeline that ends 141 (a writer killed by SIGPIPE) is not reported. A caller that starts bash with SIGPIPE ignored
#   (GitHub's runner does, and bash cannot reset it) gives the writer EPIPE and exit 1 instead, which is reported: scripts do not
#   pipe a long producer into a reader that stops early (`| head`, `| grep -q`).

_lib_root() { (cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd); }
# shellcheck source=redaction.sh
source "$(dirname "${BASH_SOURCE[0]}")/redaction.sh"

_LIB_UI=''
_LIB_PASS=0
_LIB_FAIL=0
_LIB_ROWS=()
_LIB_CLEAN=()
_LIB_T0=${SECONDS}
_LIB_SUMMARIZED=0

# _lib_ui: once, on first output: the script's name, the symbols (INFRA_ASCII=1: OK, FAIL, WARN, >) and the colours.
_lib_ui() {
  [[ -z "${_LIB_UI}" ]] || return 0
  _LIB_UI=1
  _LIB_ME="${INFRA_SCRIPT:-$(basename "${BASH_SOURCE[${#BASH_SOURCE[@]} - 1]:-script}")}"
  if [[ "${INFRA_ASCII:-}" == 1 ]]; then
    _LIB_OK=OK _LIB_ERR=FAIL _LIB_WARN=WARN _LIB_RUN='>' _LIB_READ='<'
  else
    _LIB_OK='✓' _LIB_ERR='✗' _LIB_WARN='⚠' _LIB_RUN='▶' _LIB_READ='▷'
  fi
  if [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then
    _LIB_RED=$'\033[31m' _LIB_GRN=$'\033[32m' _LIB_YEL=$'\033[33m' _LIB_DIM=$'\033[2m' _LIB_BOLD=$'\033[1m' _LIB_OFF=$'\033[0m'
  else
    _LIB_RED='' _LIB_GRN='' _LIB_YEL='' _LIB_DIM='' _LIB_BOLD='' _LIB_OFF=''
  fi
}
_lib_gha() { [[ "${GITHUB_ACTIONS:-}" == true ]]; }

# _lib_bash_version: the running bash's version; a function so a test can redefine it (no environment variable overrides the check).
_lib_bash_version() { printf '%s' "${BASH_VERSION}"; }
# lib_init: bash 4.4 or newer (else exit 2), strict mode, the ERR trap, the cleanup registry on EXIT and the signal traps. Call it once.
lib_init() {
  local v
  v="$(_lib_bash_version)"
  _lib_ui
  if ! { [[ "${v}" =~ ^([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] > 4 || (BASH_REMATCH[1] == 4 && BASH_REMATCH[2] >= 4))); }; then
    die "bash 4.4 or newer is needed (this is ${v}); on macOS: brew install bash" 2
  fi
  set -Eeuo pipefail
  trap '_lib_on_err "$?" "$BASH_COMMAND"' ERR
  trap _lib_on_exit EXIT
  trap '_lib_on_signal INT 130' INT
  trap '_lib_on_signal TERM 143' TERM
  trap '_lib_on_signal HUP 129' HUP
  ! is_on INFRA_VERBOSE || verbose_on
}

# --- output: all of it on stderr, with the script's name ------------------------------------------------------------------
info() {
  _lib_ui
  printf '%s: %s\n' "${_LIB_ME}" "$*" >&2
}
ok() {
  _lib_ui
  printf '%s: %s%s%s %s\n' "${_LIB_ME}" "${_LIB_GRN}" "${_LIB_OK}" "${_LIB_OFF}" "$*" >&2
}
warn() {
  _lib_ui
  if _lib_gha; then printf '::warning::%s: %s\n' "${_LIB_ME}" "$*" >&2; else printf '%s: %s%s %s%s\n' "${_LIB_ME}" "${_LIB_YEL}" "${_LIB_WARN}" "$*" "${_LIB_OFF}" >&2; fi
}
err() {
  _lib_ui
  if _lib_gha; then printf '::error::%s: %s\n' "${_LIB_ME}" "$*" >&2; else printf '%s: %s%s %s%s\n' "${_LIB_ME}" "${_LIB_RED}" "${_LIB_ERR}" "$*" "${_LIB_OFF}" >&2; fi
}
# die MSG [CODE]: 1 by default, 2 for misuse or a refusal, 127 for a missing tool.
die() {
  err "$1"
  _LIB_SUMMARIZED=1
  exit "${2:-1}"
}
step() {
  _lib_ui
  printf '%s==>%s %s\n' "${_LIB_BOLD}" "${_LIB_OFF}" "$*" >&2
}
# display_path PATH: a path as a person reads it: repo-relative under the repository, ~/... under $HOME, otherwise unchanged (S93).
display_path() {
  local root
  root="$(_lib_root)"
  if [[ "$1" == "${root}"/* ]]; then
    printf '%s\n' "${1#"${root}"/}"
  elif [[ -n "${HOME:-}" && "$1" == "${HOME}"/* ]]; then
    printf '%s/%s\n' '~' "${1#"${HOME}"/}"
  else
    printf '%s\n' "$1"
  fi
}
# _lib_cut N TEXT: TEXT, cut to N characters with … when longer.
_lib_cut() {
  local LC_ALL=C.UTF-8
  if [[ "${#2}" -gt "$1" ]]; then printf '%s…' "${2:0:$1-1}"; else printf '%s' "$2"; fi
}
# run_banner TITLE [ARG...]: the run's header on stderr: what runs (title), where (git branch and state), when (UTC) and the command
# (repo-relative script and the ARGs, %q-quoted and masked like the run lines). Form: INFRA_BANNER=box|plain|group|off, else a box on a
# terminal, a ::group:: under GITHUB_ACTIONS, plain lines otherwise.
run_banner() {
  _lib_ui
  local form="${INFRA_BANNER:-}" title="$1" root where cmd src line rule br sha dirty=clean
  [[ "${form}" != off ]] || return 0
  shift
  if [[ -z "${form}" ]]; then
    if _lib_gha; then form=group; elif [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then form=box; else form=plain; fi
  fi
  root="$(_lib_root)"
  where="$(basename "${root}")"
  if command -v git >/dev/null && [[ "$(git -C "${root}" rev-parse --is-inside-work-tree 2>/dev/null)" == true ]]; then
    br=$(git -C "${root}" rev-parse --abbrev-ref HEAD 2>/dev/null) || br=HEAD
    sha=$(git -C "${root}" rev-parse --short HEAD 2>/dev/null) || sha=''
    [[ -z "$(git -C "${root}" status --porcelain 2>/dev/null)" ]] || dirty=dirty
    where+=" · ${br}@${sha} (${dirty})"
  fi
  src="${BASH_SOURCE[${#BASH_SOURCE[@]} - 1]}"
  src="$(display_path "$(cd "$(dirname "${src}")" && pwd)/$(basename "${src}")")"
  cmd="${src}"
  [[ $# -eq 0 ]] || cmd+=" $(_lib_quote "$@")"
  cmd="command: $(printf '%s' "${cmd}" | redaction::redact)"
  line="$(TZ=UTC printf '%(%Y-%m-%d %H:%M:%SZ)T' -1)"
  if [[ "${form}" == box ]]; then
    printf -v rule '%58s' ''
    printf '╔%s╗\n' "${rule// /═}" >&2
    for line in "${title}" "${where}" "${line}" "${cmd}"; do
      line="$(_lib_cut 56 "${line}")"
      printf '║ %s%*s ║\n' "${line}" $((56 - ${#line})) '' >&2
    done
    printf '╚%s╝\n' "${rule// /═}" >&2
  else
    if [[ "${form}" == group ]]; then
      _LIB_GROUP=1
      printf '::group::%s\n%s\n%s\n%s\n' "${title}" "${where}" "${line}" "${cmd}" >&2
    else
      printf '%s\n%s\n%s\n%s\n' "${title}" "${where}" "${line}" "${cmd}" >&2
    fi
  fi
}

# --- running commands -----------------------------------------------------------------------------------------------------
# is_on NAME [DEFAULT]: the boolean setting NAME (NAMING.md N3.5): 0 for 1, true, yes or on; 1 for 0, false, no, off or empty; unset is
# DEFAULT (empty unless given). Anything else is `✗ NAME=<value>: use 1 or 0`, exit 2.
is_on() {
  case "${!1-${2:-}}" in
    1 | true | yes | on) return 0 ;;
    0 | false | no | off | '') return 1 ;;
    *) die "$1=${!1}: use 1 or 0" 2 ;;
  esac
}
# _lib_quote ARG...: the arguments as one pasteable line, each masked raw first (one redaction::redact process per argument: a command has few
# arguments and the cost is a few milliseconds); a changed argument is single-quoted (an embedded ' as '\''), any other is %q-quoted. Quoting first
# would escape a secret's special characters and the mask, which matches the raw value, would miss it.
_lib_quote() {
  local a m out=''
  for a in "$@"; do
    m="$(printf '%s' "${a}" | redaction::redact)"
    if [[ "${m}" != "${a}" ]]; then out+="'${m//\'/\'\\\'\'}' "; else out+="$(printf '%q' "${a}") "; fi
  done
  printf '%s' "${out% }"
}
# run CMD...: print "▶ CMD..." (%q-quoted so it can be pasted, masked by redaction::redact), then run it; DRY_RUN=1 prints without running.
# Secrets travel by stdin or the environment, never in argv; the mask is the second line of defence.
run() {
  _lib_ui
  printf '%s%s%s %s\n' "${_LIB_DIM}" "${_LIB_RUN}" "${_LIB_OFF}" "$(_lib_quote "$@")" >&2
  is_on DRY_RUN || "$@"
}
dry() { is_on DRY_RUN; }
# S95 verbose reads. _LIB_VFD is a saved copy of stderr, where the ▷ lines go, so a call's own `2>/dev/null` or `2>&1` never swallows or captures them.
# It is opened by verbose_on only, so a run without -v/--verbose/INFRA_VERBOSE=1 has no extra descriptor.
_LIB_VERBOSE=0
_LIB_VFD=2
# verbose_on: turn the ▷ lines on (a script's parser calls it for --verbose and -v; lib_init calls it for INFRA_VERBOSE=1). It exports INFRA_VERBOSE=1,
# so the library scripts this one starts print theirs too.
verbose_on() {
  _lib_ui
  [[ "${_LIB_VERBOSE}" == 1 ]] || { exec {_LIB_VFD}>&2 || _LIB_VFD=2; }
  _LIB_VERBOSE=1
  export INFRA_VERBOSE=1
}
# _lib_read_line CMD...: the ▷ line, masked like the ▶ line (and its paths shown as S93 asks), when verbose is on.
_lib_read_line() {
  [[ "${_LIB_VERBOSE}" == 1 ]] || return 0
  local s root
  # shellcheck disable=SC2088 # a literal ~/ for display
  local tilde='~/'
  s="$(_lib_quote "$@")"
  root="$(_lib_root)/"
  s="${s//"${root}"/}" # S93: paths for people are repo-relative or ~/..., never the expanded home directory
  [[ -z "${HOME:-}" ]] || s="${s//"${HOME}/"/"${tilde}"}"
  printf '%s%s%s %s\n' "${_LIB_DIM}" "${_LIB_READ}" "${_LIB_OFF}" "${s}" >&"${_LIB_VFD}"
}
# run_read CMD...: a read (it changes nothing outside the script's own temp files): print "▷ CMD..." when verbose is on, then run it, also under
# DRY_RUN; same argv, same exit status. A write goes through run. retry prints the ▷ line for its command itself.
run_read() {
  _lib_read_line "$@"
  "$@"
}
# _lib_num NAME VALUE MIN: a whole number of at least MIN, else exit 2.
_lib_num() { [[ "$2" =~ ^[0-9]+$ && "$2" -ge "$3" ]] || die "retry: --$1 needs a whole number of $3 or more" 2; }
# retry [--attempts N] [--delay S] [--discard-stderr | --stderr-to FILE] [--only-timeouts] --timeout S -- CMD...: an idempotent read, tried up to N times (default 3), each try
# under `timeout --kill-after=10 S`. The pause before the next try starts at S (default 10; 0 for none), doubles and stops at 60. It returns
# the last try's status (124 for a try that timed out). CMD is an external command, never a shell function (timeout cannot run one); never
# an apply, create, set, delete or upgrade. The warning names the command, never its arguments.
# --foreground: so a terminal Ctrl-C reaches the command. 126, 127 and 130 return at once: they are not transient.
# --discard-stderr drops CMD's own stderr (it can carry a token or an address) and keeps the warning.
# --stderr-to FILE writes CMD's own stderr to FILE, truncated on each try, so FILE holds the last try's (a caller that tells a 403 from
#   another failure reads it). The warning goes to the caller's stderr, never into FILE. Not together with --discard-stderr (exit 2).
# --only-timeouts: only a try that timed out (124, or 137 when --kill-after had to kill it) is tried again; any other failure returns at once with its status (for a read whose
#   error exit is an answer, such as an HTTP 403 from gh, not a transient fault). A try whose own stderr names a network timeout or a reset
#   connection (_LIB_NET_TIMEOUT) got no answer, so it counts as one that timed out: status 124. CMD's stderr is shown after each try.
_LIB_NET_TIMEOUT='TLS handshake timeout|i/o timeout|Client\.Timeout exceeded|context deadline exceeded|connection reset by peer'
retry() {
  local attempts=3 delay=10 limit="" quiet_cmd=0 err_to="" only_to=0 n=1 rc err
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --attempts) attempts="${2:-}" && _lib_num attempts "${attempts}" 1 && shift 2 ;;
      --delay) delay="${2:-}" && _lib_num delay "${delay}" 0 && shift 2 ;;
      --discard-stderr) quiet_cmd=1 && shift ;;
      --stderr-to)
        [[ -n "${2:-}" && "${2:-}" != -* ]] || die "retry: --stderr-to needs a file name" 2
        err_to="$2" && shift 2
        ;;
      --only-timeouts) only_to=1 && shift ;;
      --timeout) limit="${2:-}" && _lib_num timeout "${limit}" 1 && shift 2 ;;
      --) shift && break ;;
      *) die "retry: unknown option: $1" 2 ;;
    esac
  done
  [[ -n "${limit}" ]] || die "retry: --timeout is required" 2
  [[ "${quiet_cmd}" == 0 || -z "${err_to}" ]] || die "retry: --stderr-to and --discard-stderr cannot be combined" 2
  [[ "${quiet_cmd}" == 0 || "${only_to}" == 1 ]] || err_to=/dev/null
  [[ $# -gt 0 ]] || die "retry: no command" 2
  _lib_read_line "$@"
  while :; do
    rc=0
    err=""
    if [[ -n "${err_to}" ]]; then
      timeout --foreground --kill-after=10 "${limit}" "$@" 2>"${err_to}" || rc=$?
      [[ "${only_to}" == 0 || ! -f "${err_to}" ]] || err="$(<"${err_to}")"
    elif [[ "${only_to}" == 1 ]]; then
      # stdout goes past the capture on fd 3, so err holds CMD's stderr alone.
      { err="$(timeout --foreground --kill-after=10 "${limit}" "$@" 2>&1 >&3)" || rc=$?; } 3>&1
      [[ -z "${err}" || "${quiet_cmd}" == 1 ]] || printf '%s\n' "${err}" >&2
    else
      timeout --foreground --kill-after=10 "${limit}" "$@" || rc=$?
    fi
    [[ "${only_to}" == 0 || "${rc}" == 0 || ! "${err}" =~ ${_LIB_NET_TIMEOUT} ]] || rc=124
    case "${rc}" in 126 | 127 | 130) return "${rc}" ;; esac
    [[ "${rc}" != 0 && "${n}" -lt "${attempts}" ]] || return "${rc}"
    [[ "${only_to}" == 0 || "${rc}" == 124 || "${rc}" == 137 ]] || return "${rc}"
    warn "$(basename "$1") failed (exit ${rc}), attempt $((n + 1)) of ${attempts} in ${delay}s"
    sleep "${delay}"
    n=$((n + 1))
    delay=$((delay * 2 > 60 ? 60 : delay * 2))
  done
}

# --- guards ---------------------------------------------------------------------------------------------------------------
# need_cmd NAME...: a missing tool exits 127 with the fix hint.
need_cmd() {
  local c
  for c in "$@"; do
    command -v "${c}" >/dev/null || die "${c} not found; run make tools" 127
  done
}
# need_env NAME...: each environment variable is set and not empty (exit 2); the value is never printed.
need_env() {
  local v
  for v in "$@"; do
    [[ -n "${!v:-}" ]] || die "${v} is not set" 2
  done
}
# need_file PATH [MODE [HINT]]: the file exists and, when MODE is given, has that mode.
need_file() {
  [[ -f "$1" ]] || die "$1 is missing${3:+ ($3)}"
  [[ -z "${2:-}" || "$(stat -c %a "$1")" == "$2" ]] || die "$1 must have mode $2 (run: chmod $2 $1)"
}
# _lib_uid: the user id; a function so a test can stub it.
_lib_uid() { id -u; }
# refuse_root: these scripts never need root (a root run would also leave root-owned files).
refuse_root() { [[ "$(_lib_uid)" != 0 ]] || die "this script never needs root; run it as your user" 2; }
# need_secret_file PATH [HINT]: a secret file is a regular file (not a symlink), owned by you, with mode 600 or stricter. Never reads it.
need_secret_file() {
  local f="$1" p owner mode
  p="$(display_path "${f}")"
  [[ -e "${f}" || -L "${f}" ]] || die "${p} is missing${2:+ ($2)}" 2
  [[ ! -L "${f}" ]] || die "${p} is a symlink; point it at the real file" 2
  [[ -f "${f}" ]] || die "${p} is not a regular file" 2
  read -r owner mode < <(stat -c '%u %a' -- "${f}")
  [[ "${owner}" == "${EUID}" ]] || die "${p} is owned by another user (uid ${owner}); it must be yours" 2
  (((8#${mode} & 8#077) == 0)) || die "${p} must have mode 600 (run: chmod 600 ${p})" 2
}
# org_default: the GitHub organization the scripts use when none is given. The only place that names it (S35).
org_default() { printf 'lodestar-platform\n'; }

# confirm_word WORD: the owner types WORD on /dev/tty. No override and no unattended answer: no terminal is exit 2, another answer exit 1.
confirm_word() {
  local word="$1" ans=''
  _lib_ui
  { : </dev/tty; } 2>/dev/null || die "type ${word} on a terminal to confirm: there is none, so nothing was changed" 2
  printf '%sType %s to continue: %s' "${_LIB_BOLD}" "${word}" "${_LIB_OFF}" >&2
  IFS= read -r ans </dev/tty || ans=''
  [[ "${ans}" == "${word}" ]] || die "not confirmed (the answer was not ${word}); nothing was changed"
}

# --- cleanup, signals and errors --------------------------------------------------------------------------------------------
# cleanup_add PATH...: the EXIT trap removes each one, whatever the exit.
cleanup_add() { _LIB_CLEAN+=("$@"); }
# _lib_on_err EXIT-CODE COMMAND: the ERR line names the first frame outside scripts/lib/ (file:line), the failing command's source text
# (masked) and the exit code. A command run through `run` shows `"$@"`: its argv is the run line above. Argument values are never printed.
_lib_on_err() {
  [[ "$1" != 141 ]] || return 0 # SIGPIPE: the reader went away; not a failure to report
  local cmd i lib n="${#BASH_SOURCE[@]}" src
  _lib_ui
  lib="$(_lib_root)/scripts/lib"
  for ((i = 1; i < n; i++)); do
    src="${BASH_SOURCE[i]}"
    [[ "$(cd "$(dirname "${src}")" 2>/dev/null && pwd)" == "${lib}" ]] || break
  done
  [[ "${i}" -lt "${n}" ]] || i=1
  cmd=$(printf '%s' "$2" | redaction::redact) || cmd='(not shown)'
  printf '%s: %s%s:%s: command failed (exit %s): %s%s\n' "${_LIB_ME}" "${_LIB_RED}" "$(display_path "${BASH_SOURCE[i]}")" "${BASH_LINENO[i - 1]}" "$1" "${cmd}" "${_LIB_OFF}" >&2
}
# _lib_on_exit: the one EXIT trap: the closing line for an unreported failure, the group end, then the cleanup registry. Keeps the run's status.
_lib_on_exit() {
  local rc=$? p
  trap - ERR
  trap '' INT TERM HUP
  set +e
  if [[ "${rc}" -ne 0 && "${rc}" -ne 141 && "${_LIB_SUMMARIZED}" != 1 ]]; then
    printf '%s%s %s failed (exit %s, %ss)%s\n' "${_LIB_RED}" "${_LIB_ERR}" "${_LIB_ME}" "${rc}" "$((SECONDS - _LIB_T0))" "${_LIB_OFF}" >&2
  fi
  [[ "${_LIB_GROUP:-}" != 1 ]] || printf '::endgroup::\n' >&2
  for p in ${_LIB_CLEAN[@]+"${_LIB_CLEAN[@]}"}; do
    [[ -n "${p}" && "${p}" != / ]] || continue
    rm -rf -- "${p}"
  done
  return "${rc}"
}
# _lib_on_signal NAME CODE: INT, TERM and HUP end the run with one line and the shell convention's exit code (130, 143, 129); the EXIT trap
# then cleans up. A foreground child finishes first (bash defers the trap).
_lib_on_signal() {
  _lib_ui
  _LIB_SUMMARIZED=1
  printf '%s%s %s stopped by SIG%s (exit %s, %ss)%s\n' "${_LIB_RED}" "${_LIB_ERR}" "${_LIB_ME}" "$1" "$2" "$((SECONDS - _LIB_T0))" "${_LIB_OFF}" >&2
  exit "$2"
}

# --- result ---------------------------------------------------------------------------------------------------------------
# pass TEXT / fail TEXT: one ✓ or ✗ line per thing checked, kept for the summary's table.
pass() {
  _lib_ui
  _LIB_PASS=$((_LIB_PASS + 1))
  _LIB_ROWS+=("${_LIB_OK}|$*")
  printf '%s%s%s %s\n' "${_LIB_GRN}" "${_LIB_OK}" "${_LIB_OFF}" "$*" >&2
}
fail() {
  _lib_ui
  _LIB_FAIL=$((_LIB_FAIL + 1))
  _LIB_ROWS+=("${_LIB_ERR}|$*")
  printf '%s%s %s%s\n' "${_LIB_RED}" "${_LIB_ERR}" "$*" "${_LIB_OFF}" >&2
  ! _lib_gha || printf '::error::%s\n' "$*" >&2
}
# summary [TEXT]: the step table (one row per pass or fail), then the result line with the time taken; exits 1 when a check failed.
# TEXT is the result when no check was counted.
summary() {
  _lib_ui
  local total=$((_LIB_PASS + _LIB_FAIL)) secs=$((SECONDS - _LIB_T0)) row sym
  local LC_ALL=C.UTF-8
  _LIB_SUMMARIZED=1
  if [[ "${total}" -gt 0 ]]; then
    printf 'result step\n' >&2
    for row in "${_LIB_ROWS[@]}"; do
      sym="${row%%|*}"
      printf '%s%*s %s\n' "${sym}" $((6 - ${#sym})) '' "${row#*|}" >&2
    done
  fi
  if [[ "${_LIB_FAIL}" -gt 0 ]]; then
    printf '%s%s %s of %s checks failed%s (%ss)\n' "${_LIB_RED}" "${_LIB_ERR}" "${_LIB_FAIL}" "${total}" "${_LIB_OFF}" "${secs}" >&2
    exit 1
  fi
  if [[ "${total}" -gt 0 ]]; then
    printf '%s%s %s checks passed%s (%ss)\n' "${_LIB_GRN}" "${_LIB_OK}" "${total}" "${_LIB_OFF}" "${secs}" >&2
  else
    printf '%s%s %s%s (%ss)\n' "${_LIB_GRN}" "${_LIB_OK}" "${1:-done}" "${_LIB_OFF}" "${secs}" >&2
  fi
}
# usage_from_header FILE: the header comment of FILE (S02), the one a script's -h prints: from the line after the shebang to the first line that is
# not a comment, each line without its "# " (or "#"). A script's usage() calls it with "${BASH_SOURCE[0]}".
usage_from_header() { awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$1"; }
# usage_error MSG: the message and the script's usage (a function it defines) on stderr, exit 2.
usage_error() {
  err "$1"
  usage >&2
  _LIB_SUMMARIZED=1
  exit 2
}
