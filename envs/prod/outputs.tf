# What the template's GitHub "production" environment needs, per service key.

output "github_variables" {
  description = "The values for the GitHub variables, keyed by the GitHub variable name. Each value is a string, or a map for a per-environment or per-service variable. Replaces the UPPER_SNAKE outputs below."
  value = {
    GCP_PROJECT_ID                     = var.project_id
    GKE_CLUSTER                        = module.gke.cluster_name
    GKE_LOCATION                       = module.gke.location
    GCP_WIF_PROVIDER                   = { for k, m in module.github_wif : k => m.workload_identity_provider }
    GCP_DEPLOYER_SA                    = { for k, m in module.github_wif : k => m.deployer_emails["production"] }
    DRIFT_WIF_PROVIDER                 = { for k, m in module.github_wif : k => m.drift_workload_identity_providers["production"] }
    DRIFT_SA                           = { for k, m in module.github_wif : k => m.drift_service_accounts["production"] }
    CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID = module.platform_secrets.secret_ids["cloudflared-tunnel-token"]
  }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_PROJECT_ID" {
  description = "Deprecated (until 2027-01-15): use github_variables. Project ID, for the GCP_PROJECT_ID environment variable."
  value       = var.project_id
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GKE_CLUSTER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Cluster name, for the GKE_CLUSTER environment variable."
  value       = module.gke.cluster_name
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GKE_LOCATION" {
  description = "Deprecated (until 2027-01-15): use github_variables. Cluster location, for the GKE_LOCATION environment variable."
  value       = module.gke.location
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_WIF_PROVIDER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of service key to its Workload Identity provider full name."
  value       = { for k, m in module.github_wif : k => m.workload_identity_provider }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "GCP_DEPLOYER_SA" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of service key to its production deployer service account e-mail."
  value       = { for k, m in module.github_wif : k => m.deployer_emails["production"] }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "DRIFT_WIF_PROVIDER" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of service key to its drift-production Workload Identity provider full name (the template's DRIFT_WIF_PROVIDER)."
  value       = { for k, m in module.github_wif : k => m.drift_workload_identity_providers["production"] }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "DRIFT_SA" {
  description = "Deprecated (until 2027-01-15): use github_variables. Map of service key to its read-only drift service account e-mail (the template's DRIFT_SA)."
  value       = { for k, m in module.github_wif : k => m.drift_service_accounts["production"] }
}

# Deprecated name, removed on or after 2027-01-15 (use github_variables).
# tflint-ignore: terraform_naming_convention
output "CLOUDFLARED_TUNNEL_TOKEN_SECRET_ID" {
  description = "Deprecated (until 2027-01-15): use github_variables. Secret Manager id of the production Cloudflare tunnel token (the value is added by hand)."
  value       = module.platform_secrets.secret_ids["cloudflared-tunnel-token"]
}

output "dns_endpoint" {
  description = "DNS-based control-plane endpoint (host name)."
  value       = module.gke.dns_endpoint
}
