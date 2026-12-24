#!/usr/bin/env bats
# shellcheck disable=SC2016 # single quotes are meant: the text is a script body, not shell to expand
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# scripts/lib/common.sh pinned directly: every function, the ASCII fallback, the ERR trap, the signals, the static rules.
# Each case runs a scratch script in a clean environment (env -i), so no setting of the caller leaks in.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  LIB="${ROOT}/scripts/lib/common.sh"
  T="${BATS_TEST_TMPDIR}/t.sh"
  # a no-wait sleep, so retry's pauses cost nothing
  mkdir -p "${BATS_TEST_TMPDIR}/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/sleeps"\n' "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/sleep"
  chmod +x "${BATS_TEST_TMPDIR}/bin/sleep"
}

# mk BODY: a scratch script that sources the library, calls lib_init, then runs BODY.
mk() {
  printf '#!/usr/bin/env bash\nsource "%s"\nlib_init\n%s\n' "${LIB}" "$1" > "${T}"
  chmod +x "${T}"
}
# sc [VAR=value]...: run the scratch script with a clean environment (stderr and stdout merged into output).
sc() {
  local code=()
  [[ "$1" =~ ^-[0-9]+$ ]] && code=("$1") && shift
  run ${code[@]+"${code[@]}"} env -i PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" HOME="${BATS_TEST_TMPDIR}" "$@" bash "${T}"
}
# on_tty CMD...: run CMD with a terminal on stdin and stderr (script(1)); the answers come from this test's stdin.
on_tty() { script -qec "$(printf '%q ' "$@")" /dev/null; }

# --- sourcing and init -------------------------------------------------------------------------------------------------------
# A caller may start bash with a signal already ignored (GitHub's runner ignores SIGPIPE, and bash cannot reset it), and `trap -p`
# then lists it before the library is sourced: "sets no trap" means the list does not change.
@test "sourcing prints nothing, sets no trap and changes no set option" {
  run env -i PATH="${PATH}" bash -c 'before=$(set +o); traps=$(trap -p); . "$1"; [[ "$(trap -p)" == "${traps}" ]] && [[ "$(set +o)" == "${before}" ]] && echo clean' _ "${LIB}"
  [ "${status}" -eq 0 ]
  [ "${output}" = clean ]
}

@test "lib_init sets the ERR and EXIT traps and strict mode" {
  mk 'trap -p ERR EXIT; [[ $- == *e* && $- == *E* && $- == *u* ]] && echo strict'
  sc
  [[ "${output}" == *"ERR"* && "${output}" == *"EXIT"* && "${output}" == *strict* ]]
}

@test "lib_init accepts bash 4.4 and 5.x, refuses 4.3 and 3.2 with exit 2; no environment variable overrides the check" {
  for v in 4.4.0 5.2.15 4.3.48 3.2.57; do
    printf '#!/usr/bin/env bash\nsource "%s"\n_lib_bash_version() { printf "%%s" "%s"; }\nlib_init\necho started\n' "${LIB}" "${v}" > "${T}"
    sc
    case "${v}" in
      4.4.0 | 5.2.15) [ "${status}" -eq 0 ] && [[ "${output}" == *started* ]] ;;
      *) [ "${status}" -eq 2 ] && [[ "${output}" == *"bash 4.4 or newer"* && "${output}" != *started* ]] ;;
    esac
  done
  mk 'echo started'
  sc LIB_BASH_VERSION=3.2.57
  [ "${status}" -eq 0 ]
}

# --- output --------------------------------------------------------------------------------------------------------------------
@test "info, ok, warn, err and step write to stderr only, with the symbols" {
  mk 'info hello; ok fine; warn careful; err bad; step one'
  run --separate-stderr env -i PATH="${PATH}" bash "${T}"
  [ -z "${output}" ]
  [[ "${stderr}" == *"t.sh: hello"* && "${stderr}" == *"✓ fine"* && "${stderr}" == *"⚠ careful"* && "${stderr}" == *"✗ bad"* && "${stderr}" == *"==> one"* ]]
}

@test "INFRA_ASCII=1 uses OK, WARN, FAIL and > and no non-ASCII character" {
  mk 'ok fine; warn careful; err bad; pass p; fail f; run true; summary || true'
  sc INFRA_ASCII=1 DRY_RUN=0
  [[ "${output}" == *"OK fine"* && "${output}" == *"WARN careful"* && "${output}" == *"FAIL bad"* && "${output}" == *"> true"* ]]
  printf '%s' "${output}" > "${BATS_TEST_TMPDIR}/out"
  run ! env LC_ALL=C grep -qP '[^\x00-\x7F]' "${BATS_TEST_TMPDIR}/out"
}

@test "NO_COLOR and a non-terminal give no escape codes; a terminal gets colour" {
  mk 'ok fine'
  sc
  [[ "${output}" != *$'\033'* ]]
  TERM=xterm run on_tty env -i TERM=xterm PATH="${PATH}" bash "${T}"
  [[ "${output}" == *$'\033['* ]]
  run on_tty env -i TERM=xterm NO_COLOR=1 PATH="${PATH}" bash "${T}"
  [[ "${output}" != *$'\033'* ]]
  run on_tty env -i TERM=dumb PATH="${PATH}" bash "${T}"
  [[ "${output}" != *$'\033'* ]]
}

@test "under GITHUB_ACTIONS the messages are ::error:: and ::warning:: annotations" {
  mk 'warn careful; err bad'
  sc GITHUB_ACTIONS=true
  [[ "${output}" == *"::warning::t.sh: careful"* && "${output}" == *"::error::t.sh: bad"* ]]
}

@test "die exits 1 by default and with the code it is given" {
  mk 'die oops'
  sc
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"✗ oops"* ]]
  mk 'die oops 7'
  sc
  [ "${status}" -eq 7 ]
}

@test "run_banner: plain lines, a group under Actions, a box on a terminal, nothing when off; the command is masked" {
  mk 'run_banner Title --token SENTINEL-tok'
  sc REDACT_T=SENTINEL-tok
  [[ "${output}" == *Title* && "${output}" == *"command: t.sh --token \*\*\*"* && "${output}" == *"UTC"* || "${output}" == *Z* ]]
  [[ "${output}" != *SENTINEL* ]]
  sc GITHUB_ACTIONS=true
  [[ "${output}" == "::group::Title"* ]]
  run on_tty env -i TERM=xterm PATH="${PATH}" bash "${T}"
  [[ "${output}" == *"╔"* && "${output}" == *"╚"* ]]
  sc INFRA_BANNER=off
  [ -z "${output}" ]
}

# --- run and dry-run ----------------------------------------------------------------------------------------------------------
@test "run prints the command after a triangle, quoted, then runs it" {
  mk 'run echo "hi there" >&2'
  sc
  [[ "${output}" == *"▶ echo hi\\ there"* ]]
  [[ "${output}" == *$'\n'"hi there"* ]]
}

@test "run masks every registered secret in the printed line" {
  mk 'run true SENTINEL-tok'
  sc REDACT_T=SENTINEL-tok
  [[ "${output}" == *"▶ true '***'"* && "${output}" != *SENTINEL* ]]
}

@test "run masks a secret with a special character before quoting it (space, \$, !, ', \", backslash), alone and inside a longer argument" {
  mk 'run curl "${V}" "x: ${V}"'
  for s in 'FAKE SENT' 'FAKE$SENT' 'FAKE!SENT' "FAKE'SENT" 'FAKE"SENT' 'FAKE\SENT'; do
    sc DRY_RUN=1 REDACT_X="${s}" V="${s}"
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"${s}"* ]]
    [[ "${output}" != *"$(printf '%q' "${s}")"* ]]
    [[ "${output}" != *"SENT"* ]]
    [[ "${output}" == *"***"* ]]
  done
}

@test "run prints a changed argument in single quotes, an unchanged one with %q" {
  mk 'run curl "x: ${V}" "a b"'
  sc DRY_RUN=1 REDACT_X="FAKE SENT" V="FAKE SENT"
  [[ "${output}" == *"'x: ***' a\\ b"* ]]
}

@test "run_banner masks a secret with a special character in its arguments" {
  mk 'run_banner Title "x: ${V}"'
  sc REDACT_X='FAKE$SENT inel' V='FAKE$SENT inel'
  [[ "${output}" != *SENT* && "${output}" == *"***"* ]]
}

@test "DRY_RUN=1 prints the command and does not run it; DRY_RUN=0 runs it; dry reports it" {
  mk 'run touch "'"${BATS_TEST_TMPDIR}"'/made"; dry && echo dry || echo wet'
  sc DRY_RUN=1
  [[ "${output}" == *"▶ touch"* && "${output}" == *dry* ]]
  [ ! -e "${BATS_TEST_TMPDIR}/made" ]
  sc DRY_RUN=0
  [ -e "${BATS_TEST_TMPDIR}/made" ]
  [[ "${output}" == *wet* ]]
}

@test "is_on: on and off words, a default, and a wrong value is exit 2 naming the variable" {
  mk 'for v in 1 true yes on; do X=$v is_on X || echo "bad $v"; done; for v in 0 false no off ""; do X=$v is_on X && echo "bad $v"; done; is_on UNSET_X 1 || echo "bad default"; echo done'
  sc
  [ "${output}" = "done" ]
  mk 'X=maybe is_on X'
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"X=maybe: use 1 or 0"* ]]
}

# --- retry ---------------------------------------------------------------------------------------------------------------------
@test "retry: succeeds at once, returns the last status after N tries, with doubling pauses" {
  mk 'retry --timeout 5 -- true && echo first-ok; retry --attempts 3 --delay 4 --timeout 5 -- false || echo "rc=$?"'
  sc
  [[ "${output}" == *first-ok* && "${output}" == *"rc=1"* ]]
  [[ "${output}" == *"false failed (exit 1), attempt 2 of 3 in 4s"* && "${output}" == *"attempt 3 of 3 in 8s"* ]]
  [ "$(tr '\n' ' ' < "${BATS_TEST_TMPDIR}/sleeps")" = "4 8 " ]
}

@test "retry: a timeout is 124, 127 returns at once, --discard-stderr hides the command's stderr" {
  mk 'retry --attempts 2 --delay 0 --timeout 1 -- sleep-forever-missing || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=127"* && "${output}" != *"attempt 2"* ]]
  printf '#!/bin/sh\necho SENTINEL-err >&2\nexit 3\n' > "${BATS_TEST_TMPDIR}/bin/noisy"
  chmod +x "${BATS_TEST_TMPDIR}/bin/noisy"
  mk 'retry --attempts 2 --delay 0 --discard-stderr --timeout 5 -- noisy || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=3"* && "${output}" != *SENTINEL* && "${output}" == *"noisy failed"* ]]
}

@test "retry --stderr-to: the file holds the last try's stderr; the warning is on stderr, not in the file" {
  printf '#!/bin/sh\necho x >> "%s/calls"\necho "try-$(wc -l < "%s/calls")" >&2\nexit 3\n' "${BATS_TEST_TMPDIR}" "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/noisy"
  chmod +x "${BATS_TEST_TMPDIR}/bin/noisy"
  mk "retry --attempts 3 --delay 0 --stderr-to '${BATS_TEST_TMPDIR}/err' --timeout 5 -- noisy || echo \"rc=\$?\""
  sc
  [[ "${output}" == *"rc=3"* && "${output}" == *"noisy failed (exit 3), attempt 3 of 3"* && "${output}" != *try-* ]]
  [ "$(cat "${BATS_TEST_TMPDIR}/err")" = "try-3" ]
}

@test "retry --stderr-to and --discard-stderr together is exit 2" {
  mk "retry --discard-stderr --stderr-to '${BATS_TEST_TMPDIR}/err' --timeout 5 -- true"
  sc -2
  [[ "${output}" == *"--stderr-to and --discard-stderr cannot be combined"* ]]
}

@test "retry --stderr-to without a file name, or with an option as the name, is exit 2" {
  for body in 'retry --stderr-to' 'retry --stderr-to --timeout 5 -- true' 'retry --stderr-to "" --timeout 5 -- true'; do
    mk "${body}"
    sc -2
    [[ "${output}" == *"retry: --stderr-to needs a file name"* ]]
  done
}

@test "retry --only-timeouts: exit 1 is tried once and returned" {
  printf '#!/bin/sh\necho x >> "%s/calls"\nexit 1\n' "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/flaky"
  chmod +x "${BATS_TEST_TMPDIR}/bin/flaky"
  mk 'retry --only-timeouts --attempts 3 --timeout 5 -- flaky || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=1"* && "${output}" != *"attempt 2"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 1 ]
}

@test "retry --only-timeouts: exit 124 then 0 is two tries, with the warning" {
  printf '#!/bin/sh\necho x >> "%s/calls"\n[ "$(wc -l < "%s/calls")" -ge 2 ] && exit 0\nexit 124\n' "${BATS_TEST_TMPDIR}" "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/flaky"
  chmod +x "${BATS_TEST_TMPDIR}/bin/flaky"
  mk 'retry --only-timeouts --attempts 3 --timeout 5 -- flaky && echo "rc=0"'
  sc
  [[ "${output}" == *"rc=0"* && "${output}" == *"flaky failed (exit 124), attempt 2 of 3 in 10s"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 2 ]
}

@test "retry --only-timeouts: exit 137 (killed after the timeout) is tried again" {
  printf '#!/bin/sh\necho x >> "%s/calls"\n[ "$(wc -l < "%s/calls")" -ge 2 ] && exit 0\nexit 137\n' "${BATS_TEST_TMPDIR}" "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/flaky"
  chmod +x "${BATS_TEST_TMPDIR}/bin/flaky"
  mk 'retry --only-timeouts --attempts 3 --timeout 5 -- flaky && echo "rc=0"'
  sc
  [[ "${output}" == *"rc=0"* && "${output}" == *"flaky failed (exit 137), attempt 2 of 3"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 2 ]
}

# net_flaky N MESSAGE: a stand-in that prints one line on stdout and fails N times with MESSAGE on stderr, then succeeds.
net_flaky() {
  printf '#!/bin/sh\necho x >> "%s/calls"\nif [ "$(wc -l < "%s/calls")" -gt %s ]; then echo answer; exit 0; fi\necho "%s" >&2\nexit 1\n' \
    "${BATS_TEST_TMPDIR}" "${BATS_TEST_TMPDIR}" "$1" "$2" > "${BATS_TEST_TMPDIR}/bin/flaky"
  chmod +x "${BATS_TEST_TMPDIR}/bin/flaky"
}

@test "retry --only-timeouts: a network timeout the command reports itself is tried again, stdout stays the answer alone" {
  for how in '' '--discard-stderr' "--stderr-to '${BATS_TEST_TMPDIR}/err'"; do
    rm -f "${BATS_TEST_TMPDIR}/calls"
    net_flaky 1 'Get https://api.example.test/x: net/http: TLS handshake timeout'
    mk "got=\"\$(retry --only-timeouts --attempts 3 --delay 0 ${how} --timeout 5 -- flaky)\"; echo \"rc=\$? got=<\${got}>\""
    sc
    [[ "${output}" == *"rc=0 got=<answer>"* && "${output}" == *"flaky failed (exit 124), attempt 2 of 3"* ]]
    [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 2 ]
    if [ -z "${how}" ]; then [[ "${output}" == *"TLS handshake timeout"* ]]; else [[ "${output}" != *"TLS handshake timeout"* ]]; fi
  done
}

@test "retry --only-timeouts: a network timeout on every try ends 124; an HTTP error is tried once and keeps its status" {
  net_flaky 9 'read tcp: connection reset by peer'
  mk 'retry --only-timeouts --attempts 3 --delay 0 --timeout 5 -- flaky || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=124"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 3 ]
  rm -f "${BATS_TEST_TMPDIR}/calls"
  net_flaky 9 'gh: Resource not accessible (HTTP 403)'
  mk 'retry --only-timeouts --attempts 3 --delay 0 --timeout 5 -- flaky || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=1"* && "${output}" == *"HTTP 403"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 1 ]
}

@test "retry without --only-timeouts still retries exit 1" {
  printf '#!/bin/sh\necho x >> "%s/calls"\nexit 1\n' "${BATS_TEST_TMPDIR}" > "${BATS_TEST_TMPDIR}/bin/flaky"
  chmod +x "${BATS_TEST_TMPDIR}/bin/flaky"
  mk 'retry --attempts 3 --timeout 5 -- flaky || echo "rc=$?"'
  sc
  [[ "${output}" == *"rc=1"* && "${output}" == *"attempt 3 of 3"* ]]
  [ "$(wc -l < "${BATS_TEST_TMPDIR}/calls")" -eq 3 ]
}

@test "retry: no timeout, no command, an unknown option or a bad number is exit 2" {
  for body in 'retry -- true' 'retry --timeout 5' 'retry --bogus' 'retry --attempts 0 --timeout 5 -- true' 'retry --timeout x -- true'; do
    mk "${body}"
    sc
    [ "${status}" -eq 2 ]
  done
}

# --- guards --------------------------------------------------------------------------------------------------------------------
@test "need_cmd exits 127 naming make tools; passes when every tool is there" {
  mk 'need_cmd bash cat; echo have; need_cmd nonexistent-tool-x'
  sc -127
  [ "${status}" -eq 127 ]
  [[ "${output}" == *have* && "${output}" == *"nonexistent-tool-x not found; run make tools"* ]]
}

@test "need_env: exit 2 naming the variable for unset or empty; never prints a value" {
  mk 'need_env GOOD; echo ok-so-far; need_env EMPTY'
  sc GOOD=SENTINEL-v EMPTY=
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"EMPTY is not set"* && "${output}" != *SENTINEL* ]]
}

@test "need_file: refuses a missing file and a wrong mode, accepts the right one" {
  f="${BATS_TEST_TMPDIR}/f"
  mk 'need_file "'"${f}"'" 600 "make it"'
  sc
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"is missing (make it)"* ]]
  : > "${f}"
  chmod 644 "${f}"
  sc
  [[ "${output}" == *"must have mode 600"* ]]
  chmod 600 "${f}"
  sc
  [ "${status}" -eq 0 ]
}

@test "need_secret_file: missing, symlink, loose mode refused with exit 2; mode 600 accepted; the content is never read" {
  f="${BATS_TEST_TMPDIR}/secret"
  mk 'need_secret_file "'"${f}"'" "ask the owner"'
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"is missing (ask the owner)"* ]]
  printf 'SENTINEL-secret\n' > "${f}"
  chmod 644 "${f}"
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"must have mode 600"* && "${output}" != *SENTINEL* ]]
  chmod 600 "${f}"
  sc
  [ "${status}" -eq 0 ]
  ln -s "${f}" "${BATS_TEST_TMPDIR}/link"
  mk 'need_secret_file "'"${BATS_TEST_TMPDIR}"'/link"'
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"is a symlink"* ]]
}

@test "refuse_root: exit 2 for uid 0, passes for another user" {
  mk '_lib_uid() { echo 0; }; refuse_root'
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"never needs root"* ]]
  mk '_lib_uid() { echo 1000; }; refuse_root; echo fine'
  sc
  [ "${status}" -eq 0 ]
}

@test "org_default prints the organization once, on stdout" {
  mk 'org_default'
  run --separate-stderr env -i PATH="${PATH}" bash "${T}"
  [ "${output}" = lodestar-platform ]
}

@test "display_path: repo-relative, ~/ under HOME, else unchanged" {
  mk 'display_path "'"${ROOT}"'/scripts/x.sh"; display_path "$HOME/a/b"; display_path /etc/hosts'
  sc
  [ "${output}" = $'scripts/x.sh\n~/a/b\n/etc/hosts' ]
}

# --- confirm_word --------------------------------------------------------------------------------------------------------------
@test "confirm_word: the word on the terminal confirms; another answer is exit 1" {
  mk 'confirm_word apply && echo confirmed'
  run on_tty env -i PATH="${PATH}" bash "${T}" <<< "apply"
  [[ "${output}" == *confirmed* ]]
  run on_tty env -i PATH="${PATH}" bash "${T}" <<< "yes"
  [[ "${output}" == *"not confirmed (the answer was not apply); nothing was changed"* && "${output}" != *confirmed$'\r'* ]]
}

@test "confirm_word: a wrong answer is never repeated (a pasted token must not be printed)" {
  mk 'confirm_word apply'
  run on_tty env -i PATH="${PATH}" bash "${T}" <<< "SENTINEL-answer-x"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"not confirmed (the answer was not apply); nothing was changed"* ]]
  # the pseudo-terminal echoes what is typed, once; the library must add no second copy
  [ "$(grep -o 'SENTINEL-answer-x' <<<"${output}" | wc -l)" -le 1 ]
  run ! grep 'not confirmed.*SENTINEL' <<<"${output}"
}

@test "confirm_word: no terminal is exit 2, and nothing in the environment answers it" {
  mk 'confirm_word apply && echo confirmed'
  run setsid -w env -i PATH="${PATH}" YES=1 LIB_YES=1 bash "${T}" <<< "apply"
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"there is none"* && "${output}" != *confirmed* ]]
}

# --- errors, cleanup, signals --------------------------------------------------------------------------------------------------
@test "the ERR trap names the file, the line, the command and the exit code" {
  mk 'false'
  sc
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"t.sh:"* && "${output}" == *"command failed (exit 1): false"* && "${output}" == *"failed (exit 1"* ]]
}

@test "the ERR trap prints the source text, never an argument value (SENTINEL stays out)" {
  mk 'tok=x; fail_it() { false "$1" "${tok}"; }; fail_it SENTINEL-arg'
  sc REDACT_T=SENTINEL-arg
  [ "${status}" -eq 1 ]
  [[ "${output}" == *'false "$1" "${tok}"'* && "${output}" != *SENTINEL* ]]
  mk 'tok=SENTINEL-in-var; fail_it() { false "$1" "${tok}"; }; fail_it SENTINEL-arg'
  sc
  [[ "${output}" != *SENTINEL* ]]
}

@test "a failing command under run: the run line is printed masked and the ERR line shows no value" {
  mk 'run false SENTINEL-tok'
  sc REDACT_T=SENTINEL-tok
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"▶ false '***'"* && "${output}" == *'"$@"'* && "${output}" != *SENTINEL* ]]
}

@test "the ERR trap masks a registered secret that is written into the command text" {
  mk 'false SENTINEL-lit'
  sc REDACT_T=SENTINEL-lit
  [[ "${output}" == *"false ***"* && "${output}" != *SENTINEL* ]]
}

# The script runs with SIGPIPE at its default (env --default-signal), as on a workstation: a writer to a closed pipe dies of it (141).
# Under a caller that ignores SIGPIPE, the writer gets EPIPE and exits 1 instead, which the ERR trap rightly reports (next test).
@test "SIGPIPE is not reported as a failure" {
  mk 'seq 1 100000 | head -n 1 >/dev/null; yes | head -n 1'
  run -141 env -i --default-signal=PIPE PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" HOME="${BATS_TEST_TMPDIR}" bash "${T}"
  [[ "${output}" != *"command failed"* && "${output}" != *"failed (exit"* ]]
}

@test "with SIGPIPE ignored by the caller, a writer to a closed pipe exits 1 and is reported (no 141 to recognise)" {
  mk 'seq 1 100000 | head -n 1 >/dev/null'
  run env -i --ignore-signal=PIPE PATH="${BATS_TEST_TMPDIR}/bin:${PATH}" HOME="${BATS_TEST_TMPDIR}" bash "${T}"
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"command failed (exit 1)"* ]]
}

@test "cleanup_add paths are gone after the script exits, whatever the exit" {
  mk 'mkdir "'"${BATS_TEST_TMPDIR}"'/d1"; cleanup_add "'"${BATS_TEST_TMPDIR}"'/d1"; exit 3'
  sc
  [ "${status}" -eq 3 ]
  [ ! -e "${BATS_TEST_TMPDIR}/d1" ]
  mk 'touch "'"${BATS_TEST_TMPDIR}"'/d2"; cleanup_add "'"${BATS_TEST_TMPDIR}"'/d2"; false'
  sc
  [ ! -e "${BATS_TEST_TMPDIR}/d2" ]
}

@test "a script that dies without a summary ends with a failed line" {
  mk 'false'
  sc
  [[ "${output}" == *"✗ t.sh failed (exit 1"* ]]
}

@test "signals: TERM, INT and HUP run the cleanup and exit 143, 130 and 129" {
  for pair in TERM:143 INT:130 HUP:129; do
    sig="${pair%%:*}"
    want="${pair##*:}"
    rm -f "${BATS_TEST_TMPDIR}/sig"
    mk 'touch "'"${BATS_TEST_TMPDIR}"'/sig"; cleanup_add "'"${BATS_TEST_TMPDIR}"'/sig"; kill -'"${sig}"' $$; echo not-reached'
    sc
    [ "${status}" -eq "${want}" ]
    [[ "${output}" == *"stopped by SIG${sig}"* && "${output}" != *not-reached* ]]
    [ ! -e "${BATS_TEST_TMPDIR}/sig" ]
  done
}

# --- result --------------------------------------------------------------------------------------------------------------------
@test "summary: every check passed gives the step table, a count and exit 0" {
  mk 'pass one; pass two; summary'
  sc
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"result step"* && "${output}" == *"✓      one"* && "${output}" == *"✓ 2 checks passed"* ]]
}

@test "summary: a failed check is a ✗ row, the count and exit 1; no checks prints TEXT" {
  mk 'pass one; fail two; summary'
  sc
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"✗      two"* && "${output}" == *"✗ 1 of 2 checks failed"* ]]
  mk 'summary "all good"'
  sc
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"✓ all good"* ]]
}

@test "fail under GITHUB_ACTIONS also prints an ::error:: annotation" {
  mk 'fail broken; true'
  sc GITHUB_ACTIONS=true
  [[ "${output}" == *"::error::broken"* ]]
}

@test "usage_error prints the message and the script's usage, exit 2" {
  mk 'usage() { echo "Usage: t.sh [x]"; }; usage_error "unknown option: -z"'
  sc
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"✗ unknown option: -z"* && "${output}" == *"Usage: t.sh"* ]]
}

@test "usage_from_header strips '# ' and '#' and stops at the first line that is not a comment" {
  printf '#!/usr/bin/env bash\n# Purpose line.\n#\n# Usage: t.sh [x]\n#   indented\n#no space\nset -e\n# not part of it\n' > "${BATS_TEST_TMPDIR}/h.sh"
  run env -i PATH="${PATH}" bash -c 'source "$1"; lib_init; usage_from_header "$2"' _ "${LIB}" "${BATS_TEST_TMPDIR}/h.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "$(printf 'Purpose line.\n\nUsage: t.sh [x]\n  indented\nno space')" ]
}

@test "usage_from_header works on a file with no non-comment line after the header, and none before the end" {
  printf '#!/usr/bin/env bash\n# One line.' > "${BATS_TEST_TMPDIR}/h.sh"
  run env -i PATH="${PATH}" bash -c 'source "$1"; lib_init; usage_from_header "$2"' _ "${LIB}" "${BATS_TEST_TMPDIR}/h.sh"
  [ "${status}" -eq 0 ]
  [ "${output}" = "One line." ]
  printf '#!/usr/bin/env bash\nset -e\n' > "${BATS_TEST_TMPDIR}/h.sh"
  run env -i PATH="${PATH}" bash -c 'source "$1"; lib_init; usage_from_header "$2"' _ "${LIB}" "${BATS_TEST_TMPDIR}/h.sh"
  [ "${status}" -eq 0 ]
  [ -z "${output}" ]
}

# --- static rules --------------------------------------------------------------------------------------------------------------
@test "no apply-path file sources common.sh (C08)" {
  cd "${ROOT}"
  run grep -nE '(source|\.)[[:space:]].*(common\.sh|lib/common)' scripts/ci-*.sh scripts/tools.sh scripts/lib/redaction.sh .github/workflows/apply.yml
  [ "${status}" -eq 1 ]
}

@test "the organization name is held only by org_default in common.sh; a script that sources common.sh does not hard-code it" {
  cd "${ROOT}"
  [ "$(grep -c 'lodestar-platform' scripts/lib/common.sh)" -eq 1 ]
  grep -q "^org_default() { printf 'lodestar-platform" scripts/lib/common.sh
  run grep -l 'lodestar-platform' scripts/lib/redaction.sh
  [ "${status}" -eq 1 ]
  for f in scripts/*.sh; do
    if grep -qE '(source|\.)[[:space:]].*common\.sh' "${f}"; then
      run grep -n 'lodestar-platform' "${f}"
      [ "${status}" -eq 1 ]
    fi
  done
}

@test "no library file shares its name with a script in scripts/ (S92)" {
  for f in "${ROOT}"/scripts/lib/*; do
    [ ! -e "${ROOT}/scripts/$(basename "${f}")" ]
  done
}

# --- S95: verbose reads (I7a) --------------------------------------------------------------------------------------------------
@test "run_read: nothing but the command's output when verbose is off" {
  mk 'run_read echo hi'
  sc
  [ "${status}" -eq 0 ]
  [ "${output}" = hi ]
}

@test "run_read: INFRA_VERBOSE=1 prints a ▷ line first, then runs the command" {
  mk 'run_read echo "two words"'
  sc INFRA_VERBOSE=1
  [ "${status}" -eq 0 ]
  [ "${lines[0]}" = "▷ echo two\\ words" ]
  [ "${lines[1]}" = "two words" ]
}

@test "run_read: verbose_on (the parser hook) turns it on, and exports INFRA_VERBOSE for child scripts" {
  mk 'verbose_on; run_read sh -c "echo \${INFRA_VERBOSE}"'
  sc
  [[ "${lines[0]}" == "▷ sh -c "* ]]
  [ "${lines[1]}" = 1 ]
}

@test "run_read: the ▷ line goes to the saved stderr even when the call redirects 2>/dev/null or captures 2>&1" {
  mk 'verbose_on; run_read sh -c "echo oops >&2" 2>/dev/null; x="$(run_read sh -c "echo oops >&2" 2>&1)"; echo "captured=${x}"'
  sc
  [ "${status}" -eq 0 ]
  [ "$(grep -c '^▷ ' <<<"${output}")" -eq 2 ]
  [ "$(grep -c '^oops$' <<<"${output}")" -eq 0 ]
  [[ "${output}" == *"captured=oops"* ]]
}

@test "run_read: stdout is byte-identical with verbose on and off" {
  mk 'run_read printf "a\nb  c\n\n"'
  sc INFRA_VERBOSE=1
  run --separate-stderr env -i PATH="${PATH}" HOME="${BATS_TEST_TMPDIR}" INFRA_VERBOSE=1 bash "${T}"
  on="${output}"
  run --separate-stderr env -i PATH="${PATH}" HOME="${BATS_TEST_TMPDIR}" bash "${T}"
  [ "${on}" = "${output}" ]
}

@test "run_read: the exit status passes through" {
  mk 'rc=0; run_read sh -c "exit 7" || rc=$?; echo "rc=${rc}"'
  sc INFRA_VERBOSE=1
  [[ "${output}" == *"rc=7"* ]]
}

@test "run_read: the line is masked like run's" {
  mk 'run_read echo token-sekret-value'
  sc INFRA_VERBOSE=1 REDACT_TOK=token-sekret-value
  [ "${status}" -eq 0 ]
  [[ "${lines[0]}" == "▷ echo "*'***'* ]]
  [ "$(grep -c '^▷ .*token-sekret-value' <<<"${output}")" -eq 0 ]
}

@test "run_read: INFRA_ASCII=1 uses the ASCII symbol" {
  mk 'run_read echo hi'
  sc INFRA_VERBOSE=1 INFRA_ASCII=1
  [ "${lines[0]}" = "< echo hi" ]
}

@test "run_read: it is printed and run under DRY_RUN (a read changes nothing)" {
  mk 'run_read echo hi'
  sc INFRA_VERBOSE=1 DRY_RUN=1
  [ "${lines[0]}" = "▷ echo hi" ]
  [ "${lines[1]}" = hi ]
}

@test "run_read: INFRA_VERBOSE=0 is off; a bad value exits 2" {
  mk 'run_read echo hi'
  sc INFRA_VERBOSE=0
  [ "${output}" = hi ]
  sc -2 INFRA_VERBOSE=maybe
  [[ "${output}" == *"INFRA_VERBOSE=maybe: use 1 or 0"* ]]
}

@test "retry prints one ▷ line for the command (not the timeout wrapper) when verbose, none otherwise" {
  mk 'retry --timeout 5 -- echo hi'
  sc INFRA_VERBOSE=1
  [ "${lines[0]}" = "▷ echo hi" ]
  [ "${lines[1]}" = hi ]
  [ "${#lines[@]}" -eq 2 ]
  sc
  [ "${output}" = hi ]
}

@test "run_read: the repository and the home directory show as repo-relative and ~/ (S93)" {
  mk 'run_read echo "${HOME}/x" "$(_lib_root)/scripts/a.sh"'
  sc INFRA_VERBOSE=1
  [ "${lines[0]}" = "▷ echo ~/x scripts/a.sh" ]
}
