# Decision records

Why the infrastructure is built the way it is: one decision per page, kept after it is made. A decision that changes gets a new page,
and the old one says which page replaced it. How to run things is in [operations](../operations/README.md).

| Record | Decision |
|---|---|
| [0001](0001-secrets-in-openbao-key-in-kms.md) | App secrets are in OpenBao; Google keeps only the key that opens it |
