output "key_ring" {
  description = "Name of the key ring."
  value       = google_kms_key_ring.this.name
}

output "crypto_key" {
  description = "Name of the unseal key."
  value       = google_kms_crypto_key.this.name
}

output "location" {
  description = "Location of the key ring."
  value       = google_kms_key_ring.this.location
}
