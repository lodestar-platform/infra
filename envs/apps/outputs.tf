# One to one with the template's GitHub variables (platform-setup.md).

output "github_variables" {
  description = "The values for the GitHub variables, keyed by the GitHub variable name. Each value is a string, or a map for a per-environment or per-service variable. Replaces the UPPER_SNAKE outputs below."
  value = {
    GCP_PROJECT_ID                     = var.project_id
    GKE_CLUSTER                        = module.gke.cluster_name
    GKE_LOCATION                       = module.gke.location
    GCP_WIF_PROVIDER                   = module.github_wif.workload_identity_provider
    GCP_DEPLOYER_SA                    = module.github_wif.deployer_emails
    DRIFT_WIF_PROVIDER                 = module.github_wif.drift_workload_identity_providers
    DRIFT_SA                           = module.github_wif.drift_service_accounts
    CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID = module.platform_secrets.secret_ids["cloudflared-tunnel-token"]
  }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_PROJECT_ID" {
  description = "Deprecated (until 2027-01-15): use github_variables. Project ID, for the GCP_PROJECT_ID repository variable."
  value       = var.project_id
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GKE_CLUSTER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Cluster name, for the GKE_CLUSTER repository variable."
  value       = module.gke.cluster_name
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GKE_LOCATION" {
  description = "Deprecated (until 2027-01-15): use github_variables. Cluster location, for the GKE_LOCATION repository variable."
  value       = module.gke.location
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_WIF_PROVIDER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Workload Identity provider full name."
  value       = module.github_wif.workload_identity_provider
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_DEPLOYER_SA" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of environment to deployer service account e-mail (one per GitHub environment)."
  value       = module.github_wif.deployer_emails
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "DRIFT_WIF_PROVIDER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of environment (dev, qa) to its drift Workload Identity provider full name, for the drift-<env> environment variable."
  value       = module.github_wif.drift_workload_identity_providers
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "DRIFT_SA" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of environment (dev, qa) to its read-only drift service account e-mail, for the drift-<env> environment variable."
  value       = module.github_wif.drift_service_accounts
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID" {
  description = "Deprecated (until 2027-01-15): use github_variables. Secret Manager id of the Cloudflare tunnel token (the value is added by hand)."
  value       = module.platform_secrets.secret_ids["cloudflared-tunnel-token"]
}

output "dns_endpoint" {
  description = "DNS-based control-plane endpoint (host name)."
  value       = module.gke.dns_endpoint
}
