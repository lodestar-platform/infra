#!/usr/bin/env bash
# Install the pinned dev toolchain into ./.tools (never system-wide, never via a piped installer).
#
# Usage: scripts/tools.sh [--dry-run] [-v|--verbose] install [name...]   install all pins, or just the named ones
#        scripts/tools.sh [-v|--verbose] list                            show the pins for this platform
#        scripts/tools.sh -h | --help                                    this text on stdout, exit 0; misuse exits 2
#   --dry-run      print what install would do; nothing is downloaded or changed
#   -v, --verbose  print each download and uv read as a ▷ line on stderr (INFRA_VERBOSE=1, V=1 make tools)
# Env: PINS (the pins file, default tools/pins.tsv), REQS (the hash-pinned requirements directory, default
# tools/requirements), TOOLS_DIR (default ./.tools), TOOLS_PROTO (curl --proto, default =https), TMPDIR, INFRA_VERBOSE,
# INFRA_ASCII.
# Exit codes: 0 done; 1 a refused or failed install (bad pin, checksum mismatch, unsafe archive, unsupported platform);
# 2 misuse (no command, an unknown command, or a bad INFRA_VERBOSE); curl's own status when a download fails (for
# example 28 on a timeout); 143 stopped by TERM (the cleanup runs); INT and HUP end it by the signal.
#
# Every download goes to a temp file, is checked against the sha256 in tools/pins.tsv, and only then extracted. A
# mismatch aborts before anything lands in .tools. Python tools install from hash-pinned requirements
# (tools/requirements/<name>.txt) into their own venv. Downloads time out: 10 s to connect, 300 s per try. curl
# itself retries a transient error (a timeout, or HTTP 408, 429, 500, 502, 503, 504) 3 times, 5 s apart; a 404 is not
# retried. The sha256 check stays the only trust.
# stdout: data (for `list`: one `<name> <version>` line per pin; `install` prints progress for people); errors go to
# stderr.
#
# standard S04, S95: standalone and bash 3.2-safe (it installs the tools the library's scripts need): it sources no
#   library and has its own minimal --verbose (a ▷ line from printf %q, no saved descriptor).
# standard S24: no run banner: it runs from make tools and prints one `==>` line per tool it installs.
# standard S20: stdout is data for `list` and progress for people in `install` (the `==>` and `done:` lines
#   make tools shows); moving that progress to stderr changes make tools' output, so it is a task of its own.
# standard S31: the pins file is checked with die (exit 1), not need_file: no library.
# standard S50, S51: no ERR trap; its own EXIT and TERM traps remove the temporary files and stop a running curl.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINS="${PINS:-${ROOT}/tools/pins.tsv}"
REQS="${REQS:-${ROOT}/tools/requirements}"
TOOLS_DIR="${TOOLS_DIR:-${ROOT}/.tools}"
DRY_RUN=false # only --dry-run sets it
VERBOSE=false # --verbose, -v or INFRA_VERBOSE=1 (1, true, yes or on) set it
case "${INFRA_VERBOSE:-}" in
  1 | true | yes | on) VERBOSE=true ;;
  0 | false | no | off | '') ;;
  *)
    echo "tools: INFRA_VERBOSE=${INFRA_VERBOSE}: use 1 or 0" >&2
    exit 2
    ;;
esac
tmp="" part="" curl_pid=""

die() {
  echo "tools: $*" >&2
  exit 1
}
cleanup() {
  [[ -z "${curl_pid}" ]] || kill "${curl_pid}" 2>/dev/null || true
  rm -rf "${tmp:-}" "${part:-}"
}
trap cleanup EXIT
trap 'exit 143' TERM

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) PLATFORM=linux-amd64 ;;
  Darwin-arm64) PLATFORM=darwin-arm64 ;;
  *) die "unsupported platform $(uname -s)-$(uname -m)" ;;
esac

# vread CMD...: when verbose, the ▷ line (INFRA_ASCII=1: <) on stderr, %q-quoted; a URL or a path, never a secret (the pins hold none). The command is run by the caller.
vread() {
  if [[ "${VERBOSE}" == "true" ]]; then
    if [[ "${INFRA_ASCII:-}" == 1 ]]; then printf '< '; else printf '▷ '; fi >&2
    printf '%q ' "$@" | sed 's/ $//' >&2
    echo >&2
  fi
  return 0
}

# run: print the argv and execute nothing under --dry-run.
run() {
  if [[ "${DRY_RUN}" == "true" ]]; then echo "  -> $*"; else "$@"; fi
}

# Executable path(s) inside the unpacked artifact: "<relpath>:<link name>" (VER is the pinned version).
exes_for() {
  case "$1" in
    bats) echo "bats-core-${VER}/bin/bats:bats" ;;
    shellcheck) echo "shellcheck-v${VER}/shellcheck:shellcheck" ;;
    tflint-ruleset-google) echo "" ;;
    *) echo "$1:$1" ;;
  esac
}

# Entry points a Python tool's venv exposes in .tools/bin.
uv_exes_for() {
  case "$1" in
    *) echo "$1" ;;
  esac
}

verify() { # file sha256
  local got
  got="$(sha256sum "$1" | cut -d' ' -f1)"
  [[ "${got}" == "$2" ]] || die "checksum mismatch for ${NAME} ${VER}: expected $2, got ${got}; refusing to install"
}

# Interpreter for scripts/safe_extract.py: a system python3 >= 3.12, else the uv-managed one.
safe_python() {
  if python3 -c 'import sys; sys.exit(sys.version_info < (3, 12))' 2>/dev/null; then
    command -v python3
  else
    uv python find --managed-python "$(pin_version python)" 2>/dev/null ||
      die "${NAME}: needs python >= 3.12 (system python3 too old; run 'scripts/tools.sh install python')"
  fi
}

# Extract with tarfile's "data" filter (refuses escaping names, links, devices; strips setuid).
safe_extract() { # archive dest
  local py
  py="$(safe_python)"
  "${py}" -I "${ROOT}/scripts/safe_extract.py" "$1" "$2" || die "${NAME}: unsafe archive; refusing to install"
}

link_exes() { # dir of the unpacked artifact
  local pair rel name
  for pair in $(exes_for "${NAME}"); do
    rel="${pair%%:*}"
    name="${pair##*:}"
    [[ "${DRY_RUN}" == "true" || -f "$1/${rel}" ]] || die "${NAME}: '${rel}' not found in the artifact"
    run chmod +x "$1/${rel}"
    run ln -sfn "$1/${rel}" "${TOOLS_DIR}/bin/${name}"
  done
}

pin_version() { # name -> version of that pin (platform "any")
  awk -F'\t' -v n="$1" '!/^#/ && $1==n && $3=="any" {print $2; exit}' "${PINS}"
}

install_uv() { # pkg
  local pkg="$1" req venv py exe pybin
  req="${REQS}/${NAME}.txt"
  [[ -f "${req}" ]] || die "${NAME}: missing hash-pinned requirements ${req}; refusing to install"
  grep -qiE "^${pkg//./\\.}==${VER//./\\.}([[:space:]\\]|\$)" "${req}" || die "${NAME}: ${req} does not pin ${pkg}==${VER}; refusing to install"
  grep -q -- '--hash=sha256:' "${req}" || die "${NAME}: ${req} has no hashes; refusing to install"
  py="$(pin_version python)"
  venv="${TOOLS_DIR}/uv-tools/${NAME}"
  echo "==> ${NAME} ${VER} (uv, --require-hashes, python ${py:-default})"
  # The uv-managed interpreter by path, never a system python that happens to match 3.13.
  if [[ "${DRY_RUN}" == "true" ]]; then
    pybin="<uv-managed python ${py:-3.13}>"
  else
    vread uv python find --managed-python "${py:-3.13}"
    pybin="$(uv python find --managed-python "${py:-3.13}" 2>/dev/null || true)"
    if [[ -z "${pybin}" ]]; then
      UV_PYTHON_BIN_DIR="${TOOLS_DIR}/bin" uv python install "${py:-3.13}"
      vread uv python find --managed-python "${py:-3.13}"
      pybin="$(uv python find --managed-python "${py:-3.13}")" || die "${NAME}: no uv-managed python ${py:-3.13}"
    fi
  fi
  run rm -rf "${venv}"
  run uv venv --quiet --python "${pybin}" "${venv}"
  run uv pip install --quiet --python "${venv}/bin/python" --require-hashes --no-deps -r "${req}"
  run mkdir -p "${TOOLS_DIR}/bin"
  for exe in $(uv_exes_for "${NAME}"); do
    run ln -sfn "${venv}/bin/${exe}" "${TOOLS_DIR}/bin/${exe}"
  done
}

install_pin() { # uses NAME VER URL SHA
  local dest file plug rc attempt warn_sym
  case "${URL}" in
    uv:python)
      run env UV_PYTHON_BIN_DIR="${TOOLS_DIR}/bin" uv python install "${VER}"
      return
      ;;
    uv:*)
      install_uv "${URL#uv:}"
      return
      ;;
  esac
  dest="${TOOLS_DIR}/opt/${NAME}-${VER}"
  if [[ -d "${dest}" && "${DRY_RUN}" != "true" ]]; then
    echo "${NAME} ${VER} already installed"
  else
    echo "==> ${NAME} ${VER} (${URL})"
    if [[ "${DRY_RUN}" == "true" ]]; then
      echo "  -> download, verify sha256 ${SHA}, extract to ${dest}"
    else
      tmp="$(mktemp -d)"
      file="${tmp}/${URL##*/}"
      # curl's own --retry skips a reset connection (exit 35, 52, 56); those get 2 more tries here, 5 s apart. Any other exit fails at once, with curl's status.
      # A partial file from a failed try is overwritten by the next one (-o) and removed with tmp; verify never sees it.
      # The failure lines use echo and exit "${rc}", not die: die always exits 1, and the status must stay curl's.
      attempt=1
      while :; do
        # In the background so a SIGTERM is handled at once, not after the download ends.
        vread curl -fsSL --retry 3 --retry-delay 5 --retry-connrefused --connect-timeout 10 --max-time 300 --proto "${TOOLS_PROTO:-=https}" --proto-redir =https -o "${file}" "${URL}"
        curl -fsSL --retry 3 --retry-delay 5 --retry-connrefused --connect-timeout 10 --max-time 300 --proto "${TOOLS_PROTO:-=https}" --proto-redir =https -o "${file}" "${URL}" &
        curl_pid=$!
        rc=0
        wait "${curl_pid}" || rc=$?
        curl_pid=""
        [[ "${rc}" -ne 0 ]] || break
        case "${rc}" in
          35 | 52 | 56) ;;
          *)
            echo "tools: download of ${NAME} ${VER} failed (curl exit ${rc})" >&2
            exit "${rc}"
            ;;
        esac
        if [[ "${attempt}" -ge 3 ]]; then
          echo "tools: download of ${NAME} ${VER} failed (curl exit ${rc}) after ${attempt} attempts" >&2
          exit "${rc}"
        fi
        attempt=$((attempt + 1))
        warn_sym='⚠'
        [[ "${INFRA_ASCII:-}" != 1 ]] || warn_sym=WARN
        echo "${warn_sym} download of ${NAME} reset (curl exit ${rc}), attempt ${attempt} of 3" >&2
        sleep 5
      done
      verify "${file}" "${SHA}"
      part="${dest}.part"
      rm -rf "${part}"
      mkdir -p "${part}"
      if [[ "${URL}" == *.tar.* || "${URL}" == *.tgz || "${URL}" == *.zip ]]; then
        safe_extract "${file}" "${part}"
      else
        cp "${file}" "${part}/${NAME}"
      fi
      mv "${part}" "${dest}"
      part=""
      rm -rf "${tmp}"
      tmp=""
    fi
  fi
  if [[ "${NAME}" == tflint-ruleset-google ]]; then
    # tflint's plugin layout: <plugin dir>/<source>/<version>/<binary>; Makefile sets TFLINT_PLUGIN_DIR.
    plug="${TOOLS_DIR}/tflint-plugins/github.com/terraform-linters/${NAME}/${VER}"
    run mkdir -p "${plug}"
    [[ "${DRY_RUN}" == "true" || -f "${dest}/${NAME}" ]] || die "${NAME}: '${NAME}' not found in the artifact"
    run chmod +x "${dest}/${NAME}"
    run ln -sfn "${dest}/${NAME}" "${plug}/${NAME}"
  else
    run mkdir -p "${TOOLS_DIR}/bin"
    link_exes "${dest}"
  fi
}

# split_row LINE: set NAME VER PLAT URL SHA from exactly five tab-separated, non-empty fields.
split_row() {
  local line="$1" rest tabs
  tabs="${line//[^$'\t']/}"
  [[ ${#tabs} -eq 4 ]] || die "malformed pin (need exactly 5 tab-separated fields): ${line}"
  NAME="${line%%$'\t'*}"
  rest="${line#*$'\t'}"
  VER="${rest%%$'\t'*}"
  rest="${rest#*$'\t'}"
  PLAT="${rest%%$'\t'*}"
  rest="${rest#*$'\t'}"
  URL="${rest%%$'\t'*}"
  SHA="${rest#*$'\t'}"
  [[ -n "${NAME}" && -n "${VER}" && -n "${PLAT}" && -n "${URL}" && -n "${SHA}" ]] || die "malformed pin (empty field): ${line}"
}

cmd_install() {
  local wanted=" $* " found=" " line n NAME VER PLAT URL SHA
  [[ -r "${PINS}" ]] || die "cannot read ${PINS}"
  while IFS= read -r line || [[ -n "${line}" ]]; do
    [[ -z "${line}" || "${line}" == \#* ]] && continue
    split_row "${line}"
    [[ "${PLAT}" == any || "${PLAT}" == "${PLATFORM}" ]] || continue
    [[ $# -eq 0 || "${wanted}" == *" ${NAME} "* ]] || continue
    found+="${NAME} "
    [[ "${URL}" == uv:* || "${SHA}" =~ ^[0-9a-f]{64}$ ]] || die "${NAME}: pin has no sha256"
    install_pin
  done <"${PINS}"
  for n in "$@"; do [[ "${found}" == *" ${n} "* ]] || die "no pin named '${n}' for ${PLATFORM}"; done
  if [[ "${DRY_RUN}" == "true" ]]; then echo "dry-run: nothing was installed"; else echo "done: tools in ${TOOLS_DIR}/bin"; fi
}

cmd_list() {
  awk -F'\t' -v p="${PLATFORM}" '!/^#/ && NF && ($3=="any" || $3==p) {print $1, $2}' "${PINS}"
}

args=()
for a in "$@"; do
  case "${a}" in
    --dry-run) DRY_RUN=true ;;
    -v | --verbose) VERBOSE=true ;;
    *) args+=("${a}") ;;
  esac
done
set -- ${args[@]+"${args[@]}"}
usage() { awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; }
case "${1:-}" in
  -h | --help) usage ;;
  install)
    shift
    cmd_install "$@"
    ;;
  list) cmd_list ;;
  *)
    usage >&2
    exit 2
    ;;
esac
