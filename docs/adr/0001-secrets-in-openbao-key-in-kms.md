# 1. App secrets are in OpenBao; Google keeps only the key that opens it

**Status:** accepted. **Date:** 2026-12-19; the first app moved on 2026-12-26.

## Context

App secrets were in Google Secret Manager. The CI identity that applies this repository may change permissions, so it could have given
itself the right to read them. The store also exists at one cloud only, while the platform should run at others too.

## Decision

- **OpenBao runs inside the cluster and holds the values.** This repository never sees one, and no CI job can log in to it.
- **Cloud KMS opens it** ([module](../../modules/gcp-openbao-unseal/)): OpenBao's own service account may use the key through Workload
  Identity, so there is no key file and a restart needs no person.
- **The key is protected from deletion,** and a change or a scheduled destruction of a key version sends a mail at once.
- **The alerts on OpenBao are defined here** ([runbook](../operations/setup/openbao-alerts.md)), outside the cluster they watch.
- **Secret Manager goes last:** an app's old values stay for 30 days after its move, as the way back, and are then removed.

## Consequences

- Good: an apply, or a leaked CI login, cannot read an app secret.
- Good: the apps' side is the same at another cloud; only the key service changes.
- Bad: **a snapshot opens only with this KMS key.** Losing the key means losing the store and every copy of it.
- Bad: OpenBao is ours to patch, back up and watch.
- Until the last app has moved, both stores exist and the old gap stays open for the values still in Google.

## Alternatives considered

- **Stay with Secret Manager** and narrow the CI identity: it must manage permissions to do its work, so the gap would only shrink.
- **OpenBao's configuration in OpenTofu:** its state would become one more secret to protect, and CI would need a login.
- **A static unseal key in the cluster:** it would lie beside the data it protects.

## Links

[The unseal key](../operations/setup/openbao-unseal-key.md), [the alerts](../operations/setup/openbao-alerts.md),
[secrets](../operations/setup/cluster-bootstrap-and-secrets.md#8-secrets).
