#!/usr/bin/env bats
# shellcheck disable=SC2154 # BATS_* variables are set by bats, not by this file
# Installer tests for scripts/tools.sh. Offline: pins point at local file:// artifacts
# (TOOLS_PROTO=file lets curl read them); nothing here touches the network.

bats_require_minimum_version 1.5.0
load clean-env

setup() {
  ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
  SCRIPT="${TOOLS_SH:-${ROOT}/scripts/tools.sh}"
  D="${BATS_TEST_TMPDIR}"
  mkdir -p "${D}/scratch"
  export TMPDIR="${D}/scratch" TOOLS_DIR="${D}/.tools" PINS="${D}/pins.tsv" TOOLS_PROTO="=file"
  printf '#!/bin/sh\necho fake\n' > "${D}/kind-linux-amd64"
}

pin() { printf 'kind\t9.9.9\tlinux-amd64\tfile://%s\t%s\n' "${D}/kind-linux-amd64" "$1" > "${PINS}"; }

@test "checksum mismatch is refused and nothing is installed" {
  pin "$(printf '0%.0s' {1..64})"
  run bash "${SCRIPT}" install kind
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"checksum mismatch"* ]]
  [ ! -e "${TOOLS_DIR}/bin" ]
  [ ! -e "${TOOLS_DIR}/opt" ]
  [ -z "$(ls -A "${D}/scratch")" ]
}

@test "matching checksum installs, second run skips" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  run bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  [ -L "${TOOLS_DIR}/bin/kind" ]
  TOOLS_PROTO="=https" run bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"already installed"* ]]
}

@test "dry run installs nothing and never calls curl, uv, tar or wget" {
  pin "$(printf '0%.0s' {1..64})"
  mkdir "${D}/stubs"
  for t in curl uv tar wget; do
    printf '#!/bin/sh\necho %s >> "%s"\nexit 1\n' "${t}" "${D}/calls.log" > "${D}/stubs/${t}"
    chmod +x "${D}/stubs/${t}"
  done
  PATH="${D}/stubs:${PATH}" run bash "${SCRIPT}" --dry-run install kind
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"nothing was installed"* ]]
  [ ! -e "${TOOLS_DIR}" ]
  [ ! -e "${D}/calls.log" ]
}

@test "a DRY_RUN environment variable does not enable dry run" {
  pin "$(printf '0%.0s' {1..64})"
  DRY_RUN=true run bash "${SCRIPT}" install kind
  [ "${status}" -ne 0 ]
  [ ! -e "${TOOLS_DIR}" ]
}

@test "a pins file with a malformed line is rejected" {
  printf 'kind\t1\tlinux-amd64\turl\n' > "${PINS}"
  run bash "${SCRIPT}" install
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"malformed pin"* ]]
  printf 'kind\t\tlinux-amd64\turl\t%s\n' "$(printf '0%.0s' {1..64})" > "${PINS}"
  run bash "${SCRIPT}" install
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"malformed pin"* ]]
}

@test "a pin without a sha256 is rejected" {
  pin "-"
  run bash "${SCRIPT}" install kind
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"no sha256"* ]]
}

@test "an archive with an escaping member is refused" {
  python3 -I - "${D}/kind-linux-amd64.tar.gz" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w:gz") as tf:
    i = tarfile.TarInfo("../escape")
    i.size = 1
    tf.addfile(i, io.BytesIO(b"x"))
PY
  sha="$(sha256sum "${D}/kind-linux-amd64.tar.gz" | cut -d' ' -f1)"
  printf 'kind\t9.9.9\tlinux-amd64\tfile://%s\t%s\n' "${D}/kind-linux-amd64.tar.gz" "${sha}" > "${PINS}"
  run bash "${SCRIPT}" install kind
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"unsafe archive"* ]]
  [ ! -e "${TOOLS_DIR}/bin" ]
  [ ! -e "${D}/escape" ]
}

@test "a zip with a symlink member is refused" {
  python3 -I - "${D}/kind-linux-amd64.zip" <<'PY'
import stat, sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    i = zipfile.ZipInfo("kind")
    i.external_attr = (stat.S_IFLNK | 0o777) << 16
    zf.writestr(i, "/etc/passwd")
PY
  sha="$(sha256sum "${D}/kind-linux-amd64.zip" | cut -d' ' -f1)"
  printf 'kind\t9.9.9\tlinux-amd64\tfile://%s\t%s\n' "${D}/kind-linux-amd64.zip" "${sha}" > "${PINS}"
  run bash "${SCRIPT}" install kind
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"unsafe archive"* ]]
  [ ! -e "${TOOLS_DIR}/bin" ]
}

@test "nothing is piped into a shell, and downloads allow only https redirects" {
  run grep -nE '(curl|wget)[^#]*\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|da)?sh\b' "${ROOT}/scripts/tools.sh" "${ROOT}/Makefile"
  [ "${status}" -ne 0 ]
  run grep -nE '\|[[:space:]]*(sudo[[:space:]]+)?(ba|z|da)?sh([[:space:]]|$)|bash <\(|sh -c "\$\(curl' "${ROOT}/scripts/tools.sh" "${ROOT}/Makefile"
  [ "${status}" -ne 0 ]
  grep -q -- '--proto-redir =https' "${ROOT}/scripts/tools.sh"
}

@test "every shipped pin has a 64-hex sha256 or a hashed requirements file" {
  while IFS=$'\t' read -r name ver _ url sha; do
    case "${name}" in '#'*|'') continue ;; esac
    if [[ "${url}" == uv:python ]]; then continue; fi
    if [[ "${url}" == uv:* ]]; then
      grep -q -- '--hash=sha256:' "${ROOT}/tools/requirements/${name}.txt"
      grep -qiE "^${url#uv:}==${ver//./\\.}( |\\\\|$)" "${ROOT}/tools/requirements/${name}.txt"
    else
      [[ "${sha}" =~ ^[0-9a-f]{64}$ ]]
      [[ "${url}" == https://* ]]
    fi
  done < "${ROOT}/tools/pins.tsv"
}

# scripts/safe_extract.py zip path, driven directly. mkzip <name> <mode-or--> <zip>
mkzip() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys, zipfile
name, mode, out = sys.argv[1:]
with zipfile.ZipFile(out, "w") as zf:
    i = zipfile.ZipInfo(name)
    if mode != "-":
        i.external_attr = int(mode, 8) << 16
    zf.writestr(i, "x")
PY
}

@test "zip: a .. member is refused and writes nothing outside dest" {
  mkzip "../evil" 100644 "${D}/a.zip"
  mkdir "${D}/dest"
  run python3 -I "${ROOT}/scripts/safe_extract.py" "${D}/a.zip" "${D}/dest"
  [ "${status}" -ne 0 ]
  [ ! -e "${D}/evil" ]
  [ -z "$(ls -A "${D}/dest")" ]
}

@test "zip: an absolute-path member is refused and writes nothing there" {
  mkzip "${D}/abs/evil" 100644 "${D}/a.zip"
  mkdir "${D}/dest"
  run python3 -I "${ROOT}/scripts/safe_extract.py" "${D}/a.zip" "${D}/dest"
  [ "${status}" -ne 0 ]
  [ ! -e "${D}/abs" ]
  [ -z "$(ls -A "${D}/dest")" ]
}

@test "zip: FIFO and character-device members are refused" {
  mkdir "${D}/dest"
  for mode in 010644 020644; do
    mkzip "special" "${mode}" "${D}/a.zip"
    run python3 -I "${ROOT}/scripts/safe_extract.py" "${D}/a.zip" "${D}/dest"
    [ "${status}" -ne 0 ]
    [ -z "$(ls -A "${D}/dest")" ]
  done
}

@test "zip: a good zip extracts and no setuid or setgid bit survives" {
  python3 -I - "${D}/good.zip" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as zf:
    d = zipfile.ZipInfo("sub/")
    d.external_attr = (0o40755 << 16) | 0x10
    zf.writestr(d, "")
    f = zipfile.ZipInfo("sub/tool")
    f.external_attr = 0o104755 << 16
    zf.writestr(f, "payload")
PY
  mkdir "${D}/dest"
  run python3 -I "${ROOT}/scripts/safe_extract.py" "${D}/good.zip" "${D}/dest"
  [ "${status}" -eq 0 ]
  [ "$(cat "${D}/dest/sub/tool")" = payload ]
  [ ! -u "${D}/dest/sub/tool" ]
  [ ! -g "${D}/dest/sub/tool" ]
}

@test "list prints 'name version' for each pin of this platform and for 'any', nothing else" {
  [[ "$(uname -s)-$(uname -m)" == Linux-x86_64 ]] || skip "the pins below are for linux-amd64"
  {
    printf '# a comment\n\n'
    printf 'kind\t9.9.9\tlinux-amd64\tfile:///x\tSENTINEL-sha\n'
    printf 'other\t1.2.3\tdarwin-arm64\tfile:///x\tSENTINEL-sha\n'
    printf 'pyt\t3.13\tany\tfile:///x\tSENTINEL-sha\n'
  } > "${PINS}"
  run --separate-stderr bash "${SCRIPT}" list
  [ "${status}" -eq 0 ]
  [ "${output}" = $'kind 9.9.9\npyt 3.13' ]
  [ -z "${stderr}" ]
}

@test "list over the repository's real pins is 'name version' lines and includes tofu" {
  PINS="${ROOT}/tools/pins.tsv" run --separate-stderr bash "${SCRIPT}" list
  [ "${status}" -eq 0 ]
  out="${output}"
  grep -q '^tofu [^ ]\+$' <<<"${out}"
  run ! grep -vE '^[a-z0-9-]+ [^ ]+$' <<<"${out}"
}

@test "an unknown command prints the usage and exits 2" {
  run bash "${SCRIPT}" nope
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"Usage: scripts/tools.sh [--dry-run] [-v|--verbose] install [name...]"* ]]
}

@test "-h and --help print the usage on stdout and exit 0" {
  for f in -h --help; do
    run --separate-stderr bash "${SCRIPT}" "${f}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Usage: scripts/tools.sh [--dry-run] [-v|--verbose] install [name...]"* ]]
    [ -z "${stderr}" ]
  done
}

@test "no command, --dry-run alone and an unknown command are usage errors (exit 2, stderr)" {
  for a in "" "--dry-run" "bogus"; do
    # shellcheck disable=SC2086 # an empty ${a} must give zero arguments
    run --separate-stderr bash "${SCRIPT}" ${a}
    [ "${status}" -eq 2 ]
    [ -z "${output}" ]
    [[ "${stderr}" == *"Usage: scripts/tools.sh [--dry-run] [-v|--verbose] install [name...]"* ]]
  done
}

@test "downloads have a connect timeout and an overall timeout" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  mkdir "${D}/stubs"
  printf '#!/bin/sh\necho "$*" >> "%s"\nexec "%s" "$@"\n' "${D}/curl.log" "$(command -v curl)" > "${D}/stubs/curl"
  chmod +x "${D}/stubs/curl"
  PATH="${D}/stubs:${PATH}" run bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  grep -q -- '--connect-timeout 10 --max-time 300' "${D}/curl.log"
}

@test "downloads retry a transient error with curl's own retry, never every error" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  mkdir "${D}/stubs"
  printf '#!/bin/sh\necho "$*" >> "%s"\nexec "%s" "$@"\n' "${D}/curl.log" "$(command -v curl)" > "${D}/stubs/curl"
  chmod +x "${D}/stubs/curl"
  PATH="${D}/stubs:${PATH}" run --separate-stderr env INFRA_VERBOSE=1 bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  grep -q -- '--retry 3 --retry-delay 5 --retry-connrefused' "${D}/curl.log"
  [[ "${stderr}" == *"--retry 3 --retry-delay 5 --retry-connrefused"* ]]
  [[ "${stderr}" != *"--retry-all-errors"* ]]
  run -1 grep -q -- '--retry-all-errors' "${D}/curl.log"
}

@test "SIGTERM during a download exits 143 and removes the temporary directory" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  mkdir "${D}/stubs"
  printf '#!/bin/sh\ntouch "%s/started"\nexec sleep 30\n' "${D}" > "${D}/stubs/curl"
  chmod +x "${D}/stubs/curl"
  PATH="${D}/stubs:${PATH}" bash "${SCRIPT}" install kind >/dev/null 2>&1 3>&- &
  pid=$!
  for _ in $(seq 100); do [ -e "${D}/started" ] && break; sleep 0.1; done
  [ -e "${D}/started" ]
  [ -n "$(ls -A "${D}/scratch")" ]
  kill -TERM "${pid}"
  rc=0
  wait "${pid}" || rc=$?
  [ "${rc}" -eq 143 ]
  [ -z "$(ls -A "${D}/scratch")" ]
}

@test "targets that run tofu create the plugin cache directory first" {
  W="${D}/clone"
  mkdir -p "${W}/modules/m" "${W}/github" "${W}/.tools/bin"
  cp "${ROOT}/Makefile" "${W}/"
  echo 'a = 1' > "${W}/modules/m/a.tf"
  echo 'a = 1' > "${W}/github/b.tf"
  # shellcheck disable=SC2016 # the stub body is literal
  printf '#!/bin/sh\n[ -d "$TF_PLUGIN_CACHE_DIR" ] || { echo "Error: The specified plugin cache dir $TF_PLUGIN_CACHE_DIR cannot be opened" >&2; exit 1; }\n' > "${W}/.tools/bin/tofu"
  chmod +x "${W}/.tools/bin/tofu"
  git -C "${W}" init -q
  git -C "${W}" add -A
  for t in fmt github-init tofu-validate; do
    rm -rf "${W}/.tools/tf-plugin-cache"
    run make -C "${W}" "${t}"
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"no OpenTofu roots yet"* ]]
    [ -d "${W}/.tools/tf-plugin-cache" ]
  done
  [[ "${output}" == *"==> tofu-validate"* ]]
  # github-apply needs a token and a terminal, so check the recipe: the directory is made before the script runs.
  run awk '/^github-apply:/ {on=1; next} on && /^[^\t]/ {exit} on && /mkdir -p .*TF_PLUGIN_CACHE_DIR/ {m=1} on && /scripts\/github-apply.sh/ {exit !m}' "${W}/Makefile"
  [ "${status}" -eq 0 ]
}

@test "--verbose prints a ▷ line on stderr before the download; nothing without it; stdout is identical" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  run --separate-stderr bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  plain="${output}"
  [[ "${stderr}" != *"▷"* ]]
  rm -rf "${TOOLS_DIR}"
  run --separate-stderr bash "${SCRIPT}" --verbose install kind
  [ "${status}" -eq 0 ]
  [ "${output}" = "${plain}" ]
  [[ "${stderr}" == *"▷ curl -fsSL --retry 3 --retry-delay 5 --retry-connrefused --connect-timeout 10"*"file://"* ]]
  rm -rf "${TOOLS_DIR}"
  run --separate-stderr env INFRA_VERBOSE=1 INFRA_ASCII=1 bash "${SCRIPT}" install kind
  [[ "${stderr}" == *"< curl -fsSL"* ]]
}

@test "--verbose before the download also works with -v and prints a ▷ line for a uv read" {
  printf 'foo\t1.0\tany\tuv:foo\t-\n' > "${PINS}"
  mkdir -p "${D}/reqs" "${D}/stubs"
  printf 'foo==1.0 --hash=sha256:aa\n' > "${D}/reqs/foo.txt"
  printf '#!/bin/sh\necho "/x/python"\n' > "${D}/stubs/uv"
  chmod +x "${D}/stubs/uv"
  PATH="${D}/stubs:${PATH}" REQS="${D}/reqs" run --separate-stderr bash "${SCRIPT}" -v install foo
  [[ "${stderr}" == *"▷ uv python find --managed-python "* ]]
}

@test "tools.sh -h lists --verbose, and it stays bash 3.2-safe (no {fd}> and no \${var@Q})" {
  run bash "${SCRIPT}" -h
  [[ "${output}" == *"--verbose"* ]]
  run ! grep -nE '\{[a-z_]+\}>|@Q' "${SCRIPT}"
}

@test "a bad INFRA_VERBOSE exits 2 and names it; 0 is off" {
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  for v in 2 maybe; do
    run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 2 ]
    [[ "${stderr}" == *"INFRA_VERBOSE=${v}: use 1 or 0"* ]]
  done
  run --separate-stderr env INFRA_VERBOSE=0 bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
}

# curl's own --retry skips a reset connection; the script retries exit 35, 52 and 56 twice more (3 tries), 5 s apart.
# reset_stubs: a curl stub that logs its arguments and exits with the Nth status of CURL_EXITS (the last repeats; a failing call leaves a partial file), a no-wait sleep.
reset_stubs() {
  local real
  real="$(command -v curl)"
  pin "$(sha256sum "${D}/kind-linux-amd64" | cut -d' ' -f1)"
  mkdir -p "${D}/stubs"
  cat > "${D}/stubs/curl" <<STUB
#!/bin/bash
echo "curl \$*" >> "${D}/calls"
n=\$(( \$(cat "${D}/curlcount" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "${D}/curlcount"
read -ra codes <<< "\${CURL_EXITS:-0}"; code=\${codes[\$((n - 1))]:-\${codes[-1]}}
if [ "\$code" != 0 ]; then
  while [ \$# -gt 0 ]; do [ "\$1" = -o ] && printf partial > "\$2"; shift; done
  echo "curl: (\$code) stub failure" >&2; exit "\$code"
fi
exec "${real}" "\$@"
STUB
  printf '#!/bin/sh\nexit 0\n' > "${D}/stubs/sleep"
  chmod +x "${D}/stubs/curl" "${D}/stubs/sleep"
  : > "${D}/calls"
}

@test "a reset connection (curl exit 35) is retried once, verbose or plain: it installs, with the ⚠ line" {
  for v in 1 0; do
    rm -rf "${TOOLS_DIR}" "${D}/curlcount"
    reset_stubs
    PATH="${D}/stubs:${PATH}" CURL_EXITS="35 0" run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 0 ]
    [[ "${stderr}" == *"⚠ download of kind reset (curl exit 35), attempt 2 of 3"* ]]
    [ "$(grep -c '^curl ' "${D}/calls")" -eq 2 ]
    [ -L "${TOOLS_DIR}/bin/kind" ]
  done
}

@test "an empty reply (curl exit 52) is retried too, verbose or plain" {
  for v in 1 0; do
    rm -rf "${TOOLS_DIR}" "${D}/curlcount"
    reset_stubs
    PATH="${D}/stubs:${PATH}" CURL_EXITS="52 0" run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 0 ]
    [[ "${stderr}" == *"curl exit 52"* ]]
    [ "$(grep -c '^curl ' "${D}/calls")" -eq 2 ]
  done
}

@test "curl exit 56 three times fails after 3 attempts with exit 56 and installs nothing, verbose or plain" {
  for v in 1 0; do
    rm -rf "${TOOLS_DIR}" "${D}/curlcount"
    reset_stubs
    PATH="${D}/stubs:${PATH}" CURL_EXITS="56" run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 56 ]
    [[ "${stderr}" == *"attempt 2 of 3"* ]]
    [[ "${stderr}" == *"attempt 3 of 3"* ]]
    [[ "${stderr}" == *"download of kind 9.9.9 failed (curl exit 56) after 3 attempts"* ]]
    [ "$(grep -c '^curl ' "${D}/calls")" -eq 3 ]
    [ ! -e "${TOOLS_DIR}/bin" ]
    [ ! -e "${TOOLS_DIR}/opt" ]
    # setup points TMPDIR at ${D}/scratch, so an empty scratch proves no partial file is left
    [ -z "$(ls -A "${D}/scratch")" ]
  done
}

@test "curl exit 22 (an HTTP 404) fails at once with its own status: one call, no retry line, verbose or plain" {
  for v in 1 0; do
    rm -rf "${TOOLS_DIR}" "${D}/curlcount"
    reset_stubs
    PATH="${D}/stubs:${PATH}" CURL_EXITS="22" run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 22 ]
    [[ "${stderr}" == *"download of kind 9.9.9 failed (curl exit 22)"* ]]
    [[ "${stderr}" != *"attempt 2 of 3"* ]]
    [ "$(grep -c '^curl ' "${D}/calls")" -eq 1 ]
  done
}

@test "every attempt passes the same curl arguments, verbose or plain" {
  for v in 1 0; do
    rm -rf "${TOOLS_DIR}" "${D}/curlcount"
    reset_stubs
    PATH="${D}/stubs:${PATH}" CURL_EXITS="35 56 0" run --separate-stderr env INFRA_VERBOSE="${v}" bash "${SCRIPT}" install kind
    [ "${status}" -eq 0 ]
    [ "$(grep -c '^curl ' "${D}/calls")" -eq 3 ]
    [ "$(sort -u "${D}/calls" | wc -l)" -eq 1 ]
    grep -qF -- 'curl -fsSL --retry 3 --retry-delay 5 --retry-connrefused --connect-timeout 10 --max-time 300 --proto =file --proto-redir =https -o ' "${D}/calls"
  done
}

@test "under INFRA_ASCII=1 the retry line is ASCII: WARN instead of ⚠" {
  reset_stubs
  PATH="${D}/stubs:${PATH}" CURL_EXITS="35 0" run --separate-stderr env INFRA_ASCII=1 bash "${SCRIPT}" install kind
  [ "${status}" -eq 0 ]
  [[ "${stderr}" == *"WARN download of kind reset (curl exit 35), attempt 2 of 3"* ]]
  run ! grep -qP '[^\x00-\x7F]' <<<"${stderr}"
}
