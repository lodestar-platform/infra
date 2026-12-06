# The token comes from the environment (GITHUB_TOKEN; for applies, the fine-grained token in github/README.md); it is never written here.
provider "github" {
  owner = var.org
}
