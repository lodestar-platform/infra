#!/usr/bin/env bash
# Exits 0 only when <plan-file> is an OpenTofu encrypted plan; 1 for a plain plan zip, an empty file or anything else.
#
# Usage: scripts/ci-plan-encrypted.sh <plan-file>
#        scripts/ci-plan-encrypted.sh -h | --help   (usage on stdout, exit 0)
#
# The OpenTofu 1.13.9 shape: a JSON object with exactly the keys
# "encrypted_data" (a non-empty string), "encryption_version" (a string) and "meta" (an object). A plain plan is a
# zip (it starts with "PK\x03\x04"). Nothing of the file is printed.
# Env: none.
# Exit codes: 0 encrypted plan; 1 anything else, or a missing argument.
#
# stdout: for people (one ::error:: line when the file is not an encrypted plan; nothing otherwise)
#
# standard S24, S31: the missing argument comes from ${1:?}, which exits 1 with bash's own message, not need_env's
#   exit 2 (frozen: the I1 goldens pin it).
# standard S50, S51: the script sets no trap (no ERR trap, no cleanup registry); it keeps no temp files.
# standard S55: the exit table above is the frozen one (C07: ci-apply.sh and apply.yml call it); there is no
#   need_cmd, so a missing jq exits 1, not 127.
set -Eeuo pipefail

case "${1:-}" in
  -h | --help)
    cat <<'EOF_USAGE'
Usage: scripts/ci-plan-encrypted.sh <plan-file>
Exits 0 only when <plan-file> is an OpenTofu encrypted plan; prints nothing of the file.
Env: none.
Exit: 0 encrypted plan; 1 anything else.
EOF_USAGE
    exit 0
    ;;
esac

f="${1:?usage: ci-plan-encrypted.sh <plan-file>}"
if [[ -s "${f}" ]] && jq -se '
    length == 1 and (.[0] | type == "object" and (keys == ["encrypted_data", "encryption_version", "meta"])
    and (.encrypted_data | type == "string" and length > 0)
    and (.encryption_version | type == "string") and (.meta | type == "object"))' "${f}" >/dev/null 2>&1; then
  exit 0
fi
echo "::error::the plan file is not an OpenTofu encrypted plan"
exit 1
