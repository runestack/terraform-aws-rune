# terraform-aws-rune

Provision a [Rune](https://github.com/runestack/rune) node on AWS:
EC2 instance, security group, optional Elastic IP, an IAM instance
profile for ECR pulls, cloud-init installation, and an optional
one-shot admin bootstrap.

> Open-source Terraform module. Tracks Rune releases under
> `var.rune_version`. Sibling of `terraform-digitalocean-rune` and
> `terraform-hetzner-rune`.

## Features

- **Single-instance** provisioning with sensible defaults
  (Ubuntu 24.04, `t3.medium`, default VPC/subnet).
- **Cloud-init** runs the upstream `install-server.sh`, pins to a
  specific `runed` version, and writes a templated `runefile.toml`.
- **Edge or worker** role via `var.node_role`. Edge nodes bind
  :80/:443, open them in the security group, and run the ACME
  orchestrator for `tls.mode = auto` services.
- **ECR without credentials.** The module creates an IAM instance
  profile with `AmazonEC2ContainerRegistryReadOnly`, so a registry
  with `auth_type = "ecr"` pulls via the instance role — no access
  keys in state or on disk. IMDSv2 is required.
- **Optional Elastic IP** for a public address that survives
  stop/start, and **IMDSv2** + an **encrypted root volume** by
  default.
- **Optional bootstrap** (`var.bootstrap = true`) that waits for
  the gRPC port, runs `rune admin bootstrap`, copies the token
  locally, and emits a ready-to-paste `rune login` command.

## Quick start

```hcl
provider "aws" {
  region = "eu-west-2"
}

module "rune" {
  source  = "runestack/rune/aws"
  version = "0.0.1"

  key_name = "my-keypair"

  node_role  = "edge"
  acme_email = "ops@example.com"

  allocate_eip = true
}

output "ip" {
  value = module.rune.public_ip
}
```

```bash
terraform init
terraform apply
```

The AWS **region** comes from the provider, not a module variable —
set it on the `aws` provider block (or `AWS_REGION`). Then point
DNS at `module.rune.public_ip` and SSH in to bootstrap, or set
`bootstrap = true` to do it automatically.

## Examples

| Path | What it shows |
|---|---|
| [`examples/minimal`](./examples/minimal) | Single worker node, no TLS. |
| [`examples/edge-with-tls`](./examples/edge-with-tls) | Edge node with ACME-managed TLS + Elastic IP. |
| [`examples/with-bootstrap`](./examples/with-bootstrap) | Edge + automated bootstrap + ECR via instance role. |

## After `terraform apply`

If you set `bootstrap = true`, you're done — paste the
`rune_login_command` output. Otherwise (Ubuntu AMIs log in as
`ubuntu` and run privileged commands via `sudo`):

```bash
ssh ubuntu@$(terraform output -raw public_ip) \
  'sudo rune admin bootstrap --out-file /tmp/rune-admin.token; sudo chmod 644 /tmp/rune-admin.token'

scp ubuntu@$(terraform output -raw public_ip):/tmp/rune-admin.token \
  ./rune-admin.token

rune login dev \
  --server $(terraform output -raw grpc_endpoint) \
  --token-file ./rune-admin.token
```

## Networking

By default the module places the instance in the account's
**default VPC** and a default subnet, and creates a security group
opening SSH, the gRPC/HTTP API ports, and (for edge nodes) :80/:443.
Override with `var.vpc_id` / `var.subnet_id`, bring your own groups
with `var.security_group_ids` (+ `create_security_group = false`),
and tighten access with the `*_allowed_cidrs` variables. Both IPv4
and IPv6 CIDRs are accepted and routed to the right rule attribute.

The auto-assigned public IP changes on every stop/start. Set
`allocate_eip = true` for any node you point DNS at or bootstrap
against.

## ECR / IAM

`create_iam_instance_profile = true` (default) creates an IAM role
+ instance profile and, when `enable_ecr_access = true` (default),
attaches `AmazonEC2ContainerRegistryReadOnly`. That lets runed mint
short-lived ECR pull tokens through the instance role:

```hcl
docker_registries = [{
  name      = "ecr"
  registry  = "123456789012.dkr.ecr.eu-west-2.amazonaws.com"
  auth_type = "ecr"
  region    = "eu-west-2"
}]
```

Attach extra policies (SSM, CloudWatch agent, cross-account ECR)
with `var.additional_iam_policy_arns`, or skip module-managed IAM
entirely by passing `var.iam_instance_profile`.

## Cloud-init is at-most-once

Cloud-init runs **only on first boot**. Changing `var.rune_version`
or any value rendered into `runefile.toml` after the instance exists
will NOT take effect on the running instance. To prevent accidental
data loss, the instance has
`lifecycle { ignore_changes = [user_data, ami] }` in
[`main.tf`](main.tf) — bumping `var.rune_version` (or a new upstream
Ubuntu AMI publish) advances the desired state in code without
triggering a destroy/recreate. Existing instances are upgraded
out-of-band; new instances created from scratch still pick up the
current values.

### Upgrade paths

| Scenario | Path |
| --- | --- |
| Routine version bump on an existing instance | Run [`scripts/upgrade-server.sh`](https://github.com/runestack/rune/blob/main/scripts/upgrade-server.sh) over SSH on the instance. It swaps the binaries, re-applies `cap_net_bind_service`, restarts `runed`, and rolls back automatically on failure. Then bump `var.rune_version` in code so new instances start at the same version. |
| Force a fresh instance on a new version | `terraform apply -replace=module.rune.aws_instance.this` — bypasses `ignore_changes` and recreates. **Wipes** `/var/lib/rune` (KEK, BadgerDB store) and any host-local volumes. |
| Re-render `runefile.toml` only | Out-of-band: edit `/etc/rune/runefile.toml` on the host and `systemctl reload runed`. The TF-rendered template is only consulted on first boot. |

See the [upgrade guide on docs.runestack.io](https://docs.runestack.io/operations/upgrades/)
for the full operator walk-through.

## Bootstrap: re-rotate

```bash
terraform apply -replace=module.rune.null_resource.bootstrap[0]
```

This re-runs the SSH bootstrap and overwrites the local token file.
The previous token is invalidated by `rune admin bootstrap` itself
(it refuses to run twice on the same server unless reset).

## Compatibility

- Terraform `>= 1.5.0`
- `hashicorp/aws` provider `>= 5.40, < 6.0`
- Ubuntu 24.04 LTS (older releases may work; not supported)

## Related modules

| Cloud | Module |
|---|---|
| AWS | This repo |
| DigitalOcean | `runestack/rune/digitalocean` |
| Hetzner Cloud | `runestack/rune/hcloud` |
| GCP | `runestack/rune/google` *(planned)* |
| Azure | `runestack/rune/azurerm` *(planned)* |

## Contributing

Issues and PRs welcome. Please run `terraform fmt -recursive` and
`terraform validate` (in the root and each `examples/*` directory)
before opening a PR; CI will block otherwise.

## License

MIT — see [LICENSE](./LICENSE).

<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->
