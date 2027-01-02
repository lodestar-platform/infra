# The registry of projects

One file for each project of the platform, `projects/<name>.yaml`, checked against [project.schema.json](project.schema.json)
by `make registry-check` (part of `make check` and of CI).

**Its reader is the [generator of tenants](https://github.com/lodestar-platform/pipelines/blob/v1.7.0/docs/tenants.md) of
`pipelines`.** From a commit of `main` it makes the image rules of every entry, and for a managed project the tenant itself.
The private repository `deploy` runs it before each state of the cluster is signed. So an entry merged here changes no
cluster by itself: it takes effect with the next signed state. A change of `registry/` alone plans and applies no OpenTofu.

No cluster runs these rules yet (as of 2026-12-31).

The repository is public. An entry holds **no identifiers**: no domain or hostname, no address, no e-mail, no account or
project number or ID.

## An entry

```yaml
name: release-trial
mode: managed
repository: release-trial
profile: lite
allow_images:
  - postgres@sha256:<64 hex digits>
environments:
  dev:
    cluster: apps
    namespaces: [release-trial-dev, release-trial-dev-db]
    image_rules: enforce
    secret_store: openbao
```

That is a managed project. A watched one has no `image_rules` and no `secret_store`:
[`fullstack-template.yaml`](projects/fullstack-template.yaml).

| Field | Meaning |
|---|---|
| `name` | equal to the file's name; lowercase, digits and `-`, at most 40 characters; not `argocd`, `default`, `platform` or `root` |
| `mode` | `watch`: image rules in audit mode and nothing else (no namespace, quota, network rule, rights, project, Application or OpenBao entry). `managed`: a tenant |
| `repository` | the repository's name in the organization, as GitHub spells it. Its images are below `ghcr.io/<organization>/<name in lower case>/` |
| `profile` | `lite`, `standard` or `production`: the profile the project releases with |
| `accept_own_signer` | optional, temporary: also admit images of the project's own build workflow. Refused with a `prod` environment |
| `allow_images` | optional: databases and helpers, each exactly as the chart writes it, with its digest. From Docker Hub, `ghcr.io`, `quay.io`, `registry.k8s.io` or `gcr.io/cloud-sql-connectors/` |
| `environments` | `dev`, `qa`, `prod`: at least one |
| `.cluster` | `apps` or `prod` |
| `.namespaces` | every namespace of the environment, the database's included. System and add-on namespaces are refused |
| `.image_rules` | `managed` only, required: `audit` or `enforce` |
| `.secret_store` | `managed` only, required: `openbao` |

What happens when Kyverno can't be reached is **not a field**. It is a rule of the generator: with `image_rules: enforce`
every environment refuses Pods it can't check, `dev` and `qa` too; under `audit` they start. A field would let a change of
the registry loosen production.

The check also refuses two entries with the same repository, or with the same namespace in one cluster, an `allow_images`
line below another entry's repository, and what looks like an identifier, comments included. It can't know every ID (a
project ID is an ordinary word), so read the difference too. A repository is a name without `/`, so no entry's images
can be below another's.

`allow_images` has no updater. When a chart moves to a new database or helper image, add its digest here first: under
`enforce` an image that is not listed is refused.

## Add a project

1. On a branch, write `registry/projects/<name>.yaml`. Start with `mode: watch` for a project that runs already.
2. Run `make tools` once, then `make registry-check`. Expect: `registry: N entries, no problem`.
3. Open a pull request. CI runs the same check; no plan and no apply follows the merge.
4. After the merge, whoever signs for the cluster renders and signs the next state of `deploy`; its guide is
   [A project joins or leaves](https://github.com/lodestar-platform/deploy/blob/main/docs/operations/deploy/platform-change.md#a-project-joins-or-leaves) (a private repository). A `managed` project also needs its private values there.

## Fields of the design that are left out

The platform design (8.1) has more. A field comes back together with its reader.

- `kind`: there are no solutions yet.
- `blueprint`: no generator of projects reads the registry.
- `stack`: the same.
- `delivery`: `managed` means GitOps, and a watched project's delivery is not touched.
- `promote`: there is no promotion yet.
- `window`: there are no deploy windows.
- `quota`: the tenant chart's own defaults apply; sizes such as `small` are not defined.
- `edge`: the tunnel is set up beside the registry.
- `node_pool`: nothing places a project on a pool. Pods choose their nodes themselves.
- `extras`: there is no extra OpenTofu per project.
- `overrides`: a gate override stays in the project's repository.
