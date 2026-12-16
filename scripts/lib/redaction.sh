# shellcheck shell=bash
# Sourced by scripts/ci-plan.sh, scripts/ci-plan-policy.sh and scripts/ci-apply.sh, and inline by apply.yml steps
# (redaction::mask_json and redaction::error_clauses by name). It is a library: no usage, no -h, no exit code of its own.
#
# Provides REDACTION_SAFE_ADDR_JQ, redaction::redact, redaction::error_clauses and redaction::mask_json (below).
# Environment: TF_VAR_* and REDACT_* (the values to redact), INFRA_MASK_JSON (redaction::mask_json), REDACT_LEAF_<n> (set here).
# Exit codes: none, except that redaction::mask_json exits the sourcing shell with 1 when a INFRA_MASK_JSON variable is not valid
# JSON.
#
# standard S04, S05: no double-source guard and no refusal to run directly or under a non-bash shell: apply.yml
#   sources this file inline in its steps and the goldens pin its output (frozen, C08). Re-sourcing only
#   redefines the same names.
# standard S50, S51: it sets no trap; the sourcing script owns its traps.
# standard S55: redaction::mask_json's exit 1 is the frozen exit code of every caller (C07).
# REDACTION_SAFE_ADDR_JQ: a jq def both scripts prepend to their program. `safe_addr` makes an address safe for the public
# summary: every TF_VAR_* value (except region and zone) and every REDACT_* value becomes ***, longest first, and
# every other character outside [A-Za-z0-9_.:/"[]=@+-] becomes ?, so no `#`, backtick, `<`, `>`, `&` or newline can
# survive to start a workflow command or markdown. Addresses go only to the summary file, in a fenced text block.
# shellcheck disable=SC2016,SC2034
REDACTION_SAFE_ADDR_JQ='
  def safe_addr:
    def clean: gsub("[^A-Za-z0-9_.:/\"\\[\\]=@+-]"; "?");
    def red($v): if ($v | length) == 0 then clean else split($v[0]) | map(red($v[1:])) | join("***") end;
    red([$ENV | to_entries[]
      | select(((.key | test("^TF_VAR_")) and .key != "TF_VAR_region" and .key != "TF_VAR_zone") or (.key | test("^REDACT_")))
      | .value | select(length > 0)] | sort_by(-length));
'
#
# redaction::redact: stdin to stdout, replacing every TF_VAR_* value (except region and zone) and every REDACT_* value with
# *** by literal match, longest first.
redaction::redact() {
  awk '
    BEGIN {
      for (k in ENVIRON) {
        if (((k ~ /^TF_VAR_/ && k != "TF_VAR_region" && k != "TF_VAR_zone") || k ~ /^REDACT_/) && ENVIRON[k] != "") v[++n] = ENVIRON[k]
      }
      for (i = 2; i <= n; i++) { x = v[i]; for (j = i - 1; j >= 1 && length(v[j]) < length(x); j--) v[j + 1] = v[j]; v[j + 1] = x }
    }
    {
      line = $0
      for (i = 1; i <= n; i++) {
        out = ""
        while ((p = index(line, v[i])) > 0) { out = out substr(line, 1, p - 1) "***"; line = substr(line, p + length(v[i])) }
        line = out line
      }
      print line
    }'
}
#
# redaction::mask_json: INFRA_MASK_JSON names environment variables (space-separated) that hold JSON, such as TF_VAR_services.
# Every string and number leaf in them, and the owner and the repo of every leaf shaped <owner>/<repo> (and the
# escaped forms of a dotted one), is registered with ::add-mask:: and exported as REDACT_LEAF_<n> for redaction::redact() and
# safe_addr. ::add-mask:: lasts only for its job, so every job that prints anything calls this before tofu runs.
# The value is read from the environment and never echoed; a parse failure prints no value and exits 1.
redaction::mask_json() {
  local name leaf out n=0
  for name in ${INFRA_MASK_JSON:-}; do
    out="$(printenv "${name}" | jq -r '
      [.. | scalars | select(type == "string" or type == "number") | tostring | split("\n")[] | select(length > 0)] as $l
      | ($l + [$l[] | select(test("^[^/]+/[^/]+$")) | split("/")[]]) as $m
      | ($m + [$m[] | select(contains(".")) | (gsub("\\."; "\\."), gsub("\\."; "\\\\."))]) | unique | .[]' 2>/dev/null)" ||
      {
        echo "::error::${name} is not valid JSON"
        exit 1
      }
    while IFS= read -r leaf; do
      [[ -n "${leaf}" ]] || continue
      echo "::add-mask::${leaf}"
      n=$((n + 1))
      export "REDACT_LEAF_${n}=${leaf}"
    done <<<"${out}"
  done
}
#
# redaction::error_clauses: a tofu log on stdin; prints at most 20 lines "Error: <clause>[ (Error NNN)]", one per line that
# starts with "Error: " (or "│ Error: "). The clause is the headline up to its first ": ", so the API detail after it
# (resource paths, numeric ids, IPs, emails) never prints; an "Error NNN" code anywhere in the line is kept. The line
# goes through redaction::redact() first, and every character outside safe_addr's set plus space, comma, parentheses, * and '
# becomes ?, so no backtick, `#`, `<`, `>` or `&` survives into a fenced block.
redaction::error_clauses() {
  redaction::redact | sed -nE 's/^(│ )?Error: //p' | head -n 20 | jq -Rr '
    ([capture("Error (?<c>[0-9]{3})").c][0]) as $c
    | "Error: " + (split(": ")[0] | gsub("[^A-Za-z0-9_.:/\"\\[\\]=@+, ()*'"'"'-]"; "?"))
      + (if $c then " (Error \($c))" else "" end)'
}
