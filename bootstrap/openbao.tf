# The unseal key of OpenBao. It is here, not in envs/apps: the CI applier's KMS role reaches only the key ring gke,
# and only the owner applies this root, so CI can't grant itself the use of the key.
module "openbao_unseal" {
  source = "../modules/gcp-openbao-unseal"

  project_id     = var.project_id
  project_number = var.project_number
  region         = var.region
  alert_email    = var.openbao_alert_email

  depends_on = [google_project_service.this]
}
