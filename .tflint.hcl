# The plugin binary is installed by `make tools` from a checksum-verified release into
# $TFLINT_PLUGIN_DIR (set by the Makefile), so `tflint --init` finds it and downloads nothing.
# Keep version in step with tools/pins.tsv.
plugin "google" {
  enabled = true
  version = "0.41.0"
  source  = "github.com/terraform-linters/tflint-ruleset-google"
}

# N6.1: snake_case names. The UPPER_SNAKE outputs of envs/apps and envs/prod carry a `# tflint-ignore` comment
# with their removal date (2027-01-15); the rule has no exclusion list.
rule "terraform_naming_convention" {
  enabled = true
}
