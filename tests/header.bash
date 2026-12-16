# shellcheck shell=bash
# shellcheck disable=SC2154 # ROOT is set by the caller's setup
# Shared by tests/script-headers.bats, tests/shell-standard.bats and tests/docs-sync.bats: read the header comment of scripts/NAME.sh.
# Each caller sets ROOT in its setup. Written with sed on purpose: the scripts' own -h uses awk, so the two cannot share a bug.

# header NAME: the header text of scripts/NAME.sh, comment markers stripped (the line after the shebang to the first non-comment line).
header() { sed -n -e '2,${/^#/!q;s/^# \{0,1\}//;p;}' "${ROOT}/scripts/$1.sh"; }
# section NAME LABEL: the lines from the one that starts with LABEL up to the next blank line.
section() { header "$1" | awk -v l="$2" 'index($0, l) == 1 { f = 1 } f && $0 == "" { exit } f'; }
# has_code SECTION-TEXT N: N stands as a listed code (after the label, "; " or ", " or at a line start), not as a stray digit in prose.
has_code() { grep -qE "(^|: |; |, )$2( |,|;|\$)" <<<"$1"; }
