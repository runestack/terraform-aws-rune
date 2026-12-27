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
- **Cloud-init** writes a templated `runefile.toml`, then runs
  `install-server.sh` from the tag in `var.rune_version`, which
  installs that release.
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
  version = "0.1.0"

  key_name = "my-keypair"

  node_role  = "edge"
  acme_email = "ops@example.com"

  allocate_eip = true
}

output "public_ip" {
  value = module.rune.public_ip
}

output "grpc_endpoint" {
  value = module.rune.grpc_endpoint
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

## Dashboard

Without TLS, which this module has no option for yet, runed serves the dashboard and
the HTTP API on the instance's own `127.0.0.1` only. To open them from your
machine, start an SSH tunnel:

```bash
ssh -N -L 7861:127.0.0.1:7861 ubuntu@$(terraform output -raw public_ip)
```

Then go to the `http_endpoint` output, `http://127.0.0.1:7861`. With another
`http_port`, use that instead of 7861.

## Networking

By default the module places the instance in the account's
**default VPC** and a default subnet, and creates a security group
opening SSH, the gRPC/HTTP API ports, and (for edge nodes) :80/:443.
Override with `var.vpc_id` / `var.subnet_id`, bring your own groups
with `var.security_group_ids` (+ `create_security_group = false`),
and tighten access with the `*_allowed_cidrs` variables. Both IPv4
and IPv6 CIDRs are accepted and routed to the right rule attribute.

If the same configuration creates the VPC or subnet, create it first, with
`terraform apply -target=<resource>`. Otherwise the first plan fails with
"Invalid count argument", because the ID isn't known yet.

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
`lifecycle { ignore_changes = [...] }` for the user data, the AMI and more, in
[`main.tf`](main.tf) — bumping `var.rune_version` (or a new upstream
Ubuntu AMI publish) advances the desired state in code without
triggering a destroy/recreate. Existing instances are upgraded
out-of-band; new instances created from scratch still pick up the
current values.

So a new version of this module, or a new `rune_version`, changes nothing
on instances that already exist: they keep running the release they were
created with until you upgrade them.

If your configuration sets `rune_version` to a release older than the module allows,
Terraform refuses to plan until you raise it. That changes nothing on the instance, so you
can do it before or after you upgrade the instance. `terraform apply` never upgrades it.

But the security group follows a changed `grpc_port`, `http_port` or `node_role` at
once, while `runed` keeps its runefile. So first make the same change in
`/etc/rune/runefile.toml` on the instance, and run `sudo systemctl restart runed`.

A changed `key_name`, `subnet_id` or `associate_public_ip_address` only affects
new instances too. To change the SSH keys of an instance that exists, edit
`/home/ubuntu/.ssh/authorized_keys` on it. It can't move to
another VPC, so Terraform refuses a `vpc_id`, or a `subnet_id`, of another one, as long as
the module manages the security group. A changed `name`, or a changed `environment` while
`name` is empty, replaces that group, which blocks new connections for a moment.

With `depends_on` on the module block, another VPC isn't refused while the resources
named there have changes to apply. Apply those first.

### Upgrade paths

| Scenario | Path |
| --- | --- |
| A newer Rune release on an existing instance | First upgrade the instance, with `rune upgrade v0.0.1-dev.155` on your machine, logged in as admin, with a CLI that is v0.0.1-dev.154 or newer too. If the instance runs a release before v0.0.1-dev.154, or `rune upgrade` says that it isn't set up for this, run this on the instance instead: `curl -fsSL https://raw.githubusercontent.com/runestack/rune/refs/tags/v0.0.1-dev.155/scripts/upgrade-server.sh \| sudo bash -s -- --version v0.0.1-dev.155`. Both go back to the old release if the new one doesn't start. Don't add `--refresh-unit` on an instance made with version 0.0.1 of this module, even if the script suggests it: runed would then run as the `rune` user, which can't read the runefile there. Then set `rune_version` to the same release, so new instances start there too. |
| Force a fresh instance on a new version | `terraform apply -replace=module.rune.aws_instance.this` — bypasses `ignore_changes` and recreates. **Wipes** `/var/lib/rune` (KEK, BadgerDB store) and any host-local volumes. |
| Re-render `runefile.toml` only | Out-of-band: edit `/etc/rune/runefile.toml` on the host and `systemctl restart runed`. The TF-rendered template is only consulted on first boot. |

See the [upgrade guide on docs.runestack.io](https://docs.runestack.io/operations/upgrades/)
for the full operator walk-through.

## If the first boot fails

The log is `/var/log/user-data.log` on the instance. cloud-init doesn't run its
script again, so neither a restart nor another `terraform apply` repairs it. Fix
the cause, then run the script yourself. It writes `/etc/rune/runefile.toml` anew, so
correct a wrong runefile in the script:

```bash
sudo bash /var/lib/cloud/instance/scripts/part-001
```

Or start over with a new instance, as long as there is nothing on this one yet:
`terraform apply -replace=module.rune.aws_instance.this`.

## Volumes that Rune created

When a server is rebuilt, Rune finds the EBS volumes of a service's `claimTemplate` by the
tags `rune.io/volume-id` and `rune.io/namespace`. Version 0.0.1 of this module removed them:
`terraform apply` took Rune's tags off every volume attached to the instance. The volumes
keep working, but a rebuilt server creates new, empty ones beside them.

To put the tags back, first update this module, or the next apply removes them again. Then
look up the `aws-ebs` volumes. A volume's `handle` is its EBS volume ID:

```bash
rune get volumes --all-namespaces -o json
aws ec2 describe-tags --filters Name=resource-id,Values=<handle>
```

Where they are missing, set them from the volume's `id`, `namespace` and `name`:

```bash
aws ec2 create-tags --resources <handle> --tags \
  Key=rune.io/volume-id,Value=<id> \
  Key=rune.io/namespace,Value=<namespace> \
  Key=rune.io/name,Value=<name>
```

A volume you declared yourself, not through a `claimTemplate`, gets a new ID on a rebuilt
server, so Rune doesn't find its old disk, with or without tags.

Terraform sets the tags of the instance's own disk only when it creates the instance,
so a changed `tags` doesn't reach that disk later.

## Delete the instance

`terraform destroy` deletes the instance with everything on its disk: `/var/lib/rune`
(KEK, BadgerDB store) and all host-local volumes. EBS volumes that Rune
created aren't in Terraform's state. They stay, and cost money until you delete
them. The admin token file on your machine stays too, and is of no more use.

Changing `instance_type` to another processor architecture deletes the same data,
because Terraform then replaces the instance. Before you apply, look for
`must be replaced` in the plan.

## Replace the admin token

Bootstrapping works once per instance: `rune admin bootstrap` refuses while an
admin token exists. So `terraform apply -replace` of the bootstrap step fails
on an instance that stays. Create a new token with the current one instead:

```bash
rune admin token create --name admin-2 --subject-id root \
  --out-file ./new-admin.token
```

The instance lists and revokes tokens only for clients on the instance itself. So
open an SSH tunnel:

```bash
ssh -N -L 17863:127.0.0.1:7863 ubuntu@$(terraform output -raw public_ip)
```

With another `grpc_port`, use that instead of 7863. In another terminal, log in through
the tunnel with the new token, and revoke the old one:

```bash
rune login dev-tunnel --server localhost:17863 \
  --token-file ./new-admin.token
rune admin token list --json   # the "id" of the old one, bootstrap-admin-...
rune admin token revoke --id <id>
```

Then log in as before, but with `./new-admin.token`, and remove the tunnel's
context with `rune context delete dev-tunnel`.

## If the bootstrap step keeps failing

When the step was interrupted, or ran on an instance that was already bootstrapped,
every apply repeats it and fails with `cluster already bootstrapped`. Don't
replace the instance for this. Look for the token at `bootstrap_token_path` on
your machine. If it never got there, copy it from the instance, where only
root can read it:

```bash
(umask 077; ssh ubuntu@<address> 'sudo cat /tmp/rune-admin.token' > ./rune-admin.token)
ssh ubuntu@<address> 'sudo rm /tmp/rune-admin.token'
```

Then tell Terraform that the step is done:

```bash
terraform untaint 'module.rune.null_resource.bootstrap[0]'
```

## Compatibility

- Terraform `>= 1.5.0`
- `hashicorp/aws` provider `>= 5.40, < 6.0`
- Ubuntu 24.04 LTS (older releases may work; not supported)

## Related modules

| Cloud | Module |
|---|---|
| AWS | This repo |
| DigitalOcean | `runestack/rune/digitalocean` |
| Hetzner Cloud | `runestack/rune/hetzner` *(planned)* |
| GCP | `runestack/rune/google` |
| Azure | `runestack/rune/azurerm` *(planned)* |

## Contributing

Issues and PRs welcome. Please run `terraform fmt -recursive` and
`terraform validate` (in the root and each `examples/*` directory)
before opening a PR; CI will block otherwise.

## License

MIT — see [LICENSE](./LICENSE).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_aws"></a> [aws](#requirement\_aws) | >= 5.40, < 6.0 |
| <a name="requirement_local"></a> [local](#requirement\_local) | >= 2.4 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3.2 |
## Providers

| Name | Version |
|------|---------|
| <a name="provider_aws"></a> [aws](#provider\_aws) | >= 5.40, < 6.0 |
| <a name="provider_null"></a> [null](#provider\_null) | >= 3.2 |
## Resources

| Name | Type |
|------|------|
| [aws_eip.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/eip) | resource |
| [aws_iam_instance_profile.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_instance_profile) | resource |
| [aws_iam_role.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy_attachment.additional](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_iam_role_policy_attachment.ecr](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource |
| [aws_instance.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/instance) | resource |
| [aws_security_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group) | resource |
| [aws_security_group_rule.egress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [aws_security_group_rule.ingress](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group_rule) | resource |
| [null_resource.bootstrap](https://registry.terraform.io/providers/hashicorp/null/latest/docs/resources/resource) | resource |
## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_acme_email"></a> [acme\_email](#input\_acme\_email) | Contact email for Let's Encrypt account registration. Required when node\_role = 'edge' and you intend to use tls.mode = auto/acme on services. | `string` | `""` | no |
| <a name="input_additional_iam_policy_arns"></a> [additional\_iam\_policy\_arns](#input\_additional\_iam\_policy\_arns) | Extra IAM policy ARNs to attach to the created role (e.g. SSM, CloudWatch agent). Only applies when the module creates the profile. | `list(string)` | `[]` | no |
| <a name="input_allocate_eip"></a> [allocate\_eip](#input\_allocate\_eip) | Allocate and associate an Elastic IP for a stable public address that survives stop/start. The auto-assigned public IP changes on every stop/start, so an EIP is recommended for any node you bootstrap against or point DNS at. | `bool` | `false` | no |
| <a name="input_ami_id"></a> [ami\_id](#input\_ami\_id) | AMI ID to launch. When empty, the module looks up the most recent Canonical Ubuntu 24.04 LTS (noble) x86\_64 image. Override for a custom or ARM image (pair with a Graviton instance\_type). | `string` | `""` | no |
| <a name="input_api_allowed_cidrs"></a> [api\_allowed\_cidrs](#input\_api\_allowed\_cidrs) | CIDR blocks allowed to reach the rune gRPC + HTTP API ports. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_associate_public_ip_address"></a> [associate\_public\_ip\_address](#input\_associate\_public\_ip\_address) | Assign an auto-assigned public IP at launch. Ignored when allocate\_eip = true (use the EIP instead). Set false for private-only nodes reached over a VPN/bastion. Only affects new instances. | `bool` | `true` | no |
| <a name="input_bootstrap"></a> [bootstrap](#input\_bootstrap) | When true, the module SSHes into the instance after cloud-init finishes, runs `rune admin bootstrap`, copies the token to local disk, and outputs a `rune login` command. | `bool` | `false` | no |
| <a name="input_bootstrap_context_name"></a> [bootstrap\_context\_name](#input\_bootstrap\_context\_name) | CLI context name used in the emitted `rune login` command. Defaults to the instance name when unset. | `string` | `""` | no |
| <a name="input_bootstrap_namespace"></a> [bootstrap\_namespace](#input\_bootstrap\_namespace) | Default namespace baked into the emitted `rune login` command. | `string` | `"default"` | no |
| <a name="input_bootstrap_ssh_private_key"></a> [bootstrap\_ssh\_private\_key](#input\_bootstrap\_ssh\_private\_key) | PEM-encoded SSH private key matching key\_name. Sensitive. Required when bootstrap = true. | `string` | `""` | no |
| <a name="input_bootstrap_ssh_user"></a> [bootstrap\_ssh\_user](#input\_bootstrap\_ssh\_user) | SSH user for the bootstrap step. AWS Ubuntu AMIs use 'ubuntu'; Amazon Linux uses 'ec2-user'. | `string` | `"ubuntu"` | no |
| <a name="input_bootstrap_token_path"></a> [bootstrap\_token\_path](#input\_bootstrap\_token\_path) | Local path where the bootstrap admin token is written. Relative paths resolve against the consuming Terraform working directory. Don't change it once the instance exists: that repeats the bootstrap, which the instance refuses. | `string` | `"rune-admin.token"` | no |
| <a name="input_bootstrap_wait_timeout"></a> [bootstrap\_wait\_timeout](#input\_bootstrap\_wait\_timeout) | How long to wait for the runed gRPC port to come up before bootstrapping. Format: '<n>m' or '<n>s'. | `string` | `"10m"` | no |
| <a name="input_cluster_cidr"></a> [cluster\_cidr](#input\_cluster\_cidr) | Cluster CIDR used by the rune networking layer for service IPs. | `string` | `"10.96.0.0/16"` | no |
| <a name="input_create_iam_instance_profile"></a> [create\_iam\_instance\_profile](#input\_create\_iam\_instance\_profile) | Create an IAM role + instance profile for the node. Ignored when iam\_instance\_profile is set. | `bool` | `true` | no |
| <a name="input_create_security_group"></a> [create\_security\_group](#input\_create\_security\_group) | Create a security group in front of the instance. Disable and pass security\_group\_ids if you manage security groups externally. | `bool` | `true` | no |
| <a name="input_docker_registries"></a> [docker\_registries](#input\_docker\_registries) | Private Docker registries rendered into [[docker.registries]] in runefile.toml. Three shapes: (1) from\_secret reference to an externally-managed Rune Secret — runed infers auth\_type from the secret's keys; (2) from\_secret + bootstrap = true + data = { ... } — runed creates/updates the secret on first start using env-expanded values supplied via var.runed\_environment; (3) inline username/password/token rendered as plaintext into the runefile (demo use only). For ECR prefer auth\_type = 'ecr' + region, backed by the instance role. In username, password, token and data, runed replaces $NAME and ${NAME} with environment variables: put a value that contains a $ into runed\_environment and refer to it by name. These values are part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials that can only read the registry, or create the Rune Secret yourself and refer to it with from\_secret. | <pre>list(object({<br/>    name      = string<br/>    registry  = string<br/>    auth_type = optional(string, "basic")<br/>    username  = optional(string, "")<br/>    password  = optional(string, "")<br/>    token     = optional(string, "")<br/>    region    = optional(string, "")<br/><br/>    from_secret           = optional(string, "")<br/>    from_secret_namespace = optional(string, "")<br/>    bootstrap             = optional(bool, false)<br/>    manage                = optional(string, "")<br/>    immutable             = optional(bool, false)<br/>    data                  = optional(map(string), {})<br/>  }))</pre> | `[]` | no |
| <a name="input_enable_detailed_monitoring"></a> [enable\_detailed\_monitoring](#input\_enable\_detailed\_monitoring) | Enable EC2 detailed (1-minute) CloudWatch monitoring. Adds cost; basic 5-minute monitoring is free. | `bool` | `false` | no |
| <a name="input_enable_ecr_access"></a> [enable\_ecr\_access](#input\_enable\_ecr\_access) | Attach AmazonEC2ContainerRegistryReadOnly to the created role so runed can pull from ECR via the instance role (docker\_registries auth\_type = 'ecr'). Only applies when the module creates the profile. | `bool` | `true` | no |
| <a name="input_environment"></a> [environment](#input\_environment) | Environment label used in the instance name and tags (e.g. 'dev', 'prod'). | `string` | `"dev"` | no |
| <a name="input_extra_inbound_tcp_ports"></a> [extra\_inbound\_tcp\_ports](#input\_extra\_inbound\_tcp\_ports) | Additional TCP ports to open inbound (gated by api\_allowed\_cidrs). Useful while you stand up apps before they sit behind the edge ingress. | `list(number)` | `[]` | no |
| <a name="input_grpc_port"></a> [grpc\_port](#input\_grpc\_port) | Port for the rune gRPC API. | `number` | `7863` | no |
| <a name="input_http_port"></a> [http\_port](#input\_http\_port) | Port for the rune HTTP API. | `number` | `7861` | no |
| <a name="input_iam_instance_profile"></a> [iam\_instance\_profile](#input\_iam\_instance\_profile) | Name of an existing IAM instance profile to attach. When set, the module does NOT create a role/profile (create\_iam\_instance\_profile is ignored). | `string` | `""` | no |
| <a name="input_ingress_allowed_cidrs"></a> [ingress\_allowed\_cidrs](#input\_ingress\_allowed\_cidrs) | CIDR blocks allowed to reach :80 and :443 when node\_role = 'edge'. Public by default since edge nodes terminate user traffic. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_instance_type"></a> [instance\_type](#input\_instance\_type) | EC2 instance type. Edge nodes terminating ACME-signed traffic should be at least 2 vCPU / 4 GB (t3.medium). | `string` | `"t3.medium"` | no |
| <a name="input_key_name"></a> [key\_name](#input\_key\_name) | Name of an existing EC2 key pair to install on the instance. Required so cloud-init / bootstrap can reach the host over SSH. | `string` | n/a | yes |
| <a name="input_log_format"></a> [log\_format](#input\_log\_format) | Log format (text or json). | `string` | `"text"` | no |
| <a name="input_log_level"></a> [log\_level](#input\_log\_level) | Log level (debug, info, warn, error). | `string` | `"info"` | no |
| <a name="input_metrics_addr"></a> [metrics\_addr](#input\_metrics\_addr) | Address for the Prometheus metrics endpoint. Default binds to loopback only; expose by setting to ':9100' AND opening the port via extra\_inbound\_tcp\_ports. | `string` | `"127.0.0.1:9100"` | no |
| <a name="input_name"></a> [name](#input\_name) | Instance name. When empty, defaults to 'rune-<environment>'. Also used as the Name tag, the security-group / IAM name prefixes, and the default bootstrap CLI context name. | `string` | `""` | no |
| <a name="input_node_role"></a> [node\_role](#input\_node\_role) | Rune node role. 'edge' nodes bind :80/:443 and run the ACME orchestrator; 'worker' nodes only run services. | `string` | `"edge"` | no |
| <a name="input_root_volume_size"></a> [root\_volume\_size](#input\_root\_volume\_size) | Root EBS volume size in GiB. | `number` | `40` | no |
| <a name="input_root_volume_type"></a> [root\_volume\_type](#input\_root\_volume\_type) | Root EBS volume type (e.g. 'gp3', 'gp2'). | `string` | `"gp3"` | no |
| <a name="input_rune_version"></a> [rune\_version](#input\_rune\_version) | Rune release to install on first boot, as a full tag, v0.0.1-dev.155 or newer. The installer comes from the same tag. The instance ignores user data changes after creation (see lifecycle block in main.tf), so changing this affects new instances only; see "Upgrade paths" in the README for an existing instance. | `string` | `"v0.0.1-dev.155"` | no |
| <a name="input_runed_environment"></a> [runed\_environment](#input\_runed\_environment) | Environment variables exported to the runed process via /etc/rune/runed.env (referenced by the systemd unit's EnvironmentFile). Use for secrets consumed by runefile bootstrap blocks (e.g. GHCR\_PAT for a registry's bootstrap data map). Pass via TF\_VAR\_runed\_environment or a sensitive tfvars file; values are written to the instance's filesystem with mode 0600. They are also part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials with as few rights as possible. | `map(string)` | `{}` | no |
| <a name="input_security_group_ids"></a> [security\_group\_ids](#input\_security\_group\_ids) | Existing security group IDs to attach. Used as-is when create\_security\_group = false; appended to the module-created group otherwise. | `list(string)` | `[]` | no |
| <a name="input_ssh_allowed_cidrs"></a> [ssh\_allowed\_cidrs](#input\_ssh\_allowed\_cidrs) | CIDR blocks allowed to reach SSH (port 22). Tighten in production. | `list(string)` | <pre>[<br/>  "0.0.0.0/0"<br/>]</pre> | no |
| <a name="input_subnet_id"></a> [subnet\_id](#input\_subnet\_id) | Subnet to launch the instance in. Empty picks a default subnet in the resolved VPC. Use a public subnet (or set allocate\_eip) so the node is reachable. | `string` | `""` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Extra tags applied to all resources. The module always adds 'Name', 'rune = true', and 'rune-environment = <environment>'. | `map(string)` | `{}` | no |
| <a name="input_vpc_id"></a> [vpc\_id](#input\_vpc\_id) | VPC to place the instance and security group in. Empty uses the account's default VPC (or, when subnet\_id is set, the subnet's VPC). | `string` | `""` | no |
## Outputs

| Name | Description |
|------|-------------|
| <a name="output_bootstrap_token_path"></a> [bootstrap\_token\_path](#output\_bootstrap\_token\_path) | Local path where the admin bootstrap token was written. Empty when bootstrap = false. |
| <a name="output_eip_allocation_id"></a> [eip\_allocation\_id](#output\_eip\_allocation\_id) | Allocation ID of the Elastic IP (empty when allocate\_eip = false). |
| <a name="output_grpc_endpoint"></a> [grpc\_endpoint](#output\_grpc\_endpoint) | Address to point the rune CLI `--server` flag at. |
| <a name="output_http_endpoint"></a> [http\_endpoint](#output\_http\_endpoint) | URL of the dashboard and the HTTP API. runed serves them on the instance's own 127.0.0.1 only: open an SSH tunnel first (see Dashboard in the README). |
| <a name="output_iam_instance_profile_name"></a> [iam\_instance\_profile\_name](#output\_iam\_instance\_profile\_name) | Name of the instance profile attached to the node (created or pre-existing; empty when none). |
| <a name="output_iam_role_name"></a> [iam\_role\_name](#output\_iam\_role\_name) | Name of the created IAM role (empty when an existing instance profile is used or none is created). |
| <a name="output_instance_id"></a> [instance\_id](#output\_instance\_id) | EC2 instance ID. |
| <a name="output_instance_name"></a> [instance\_name](#output\_instance\_name) | Instance Name tag (var.name when set, otherwise 'rune-<environment>'). |
| <a name="output_private_ip"></a> [private\_ip](#output\_private\_ip) | Private IPv4 address of the instance. |
| <a name="output_public_dns"></a> [public\_dns](#output\_public\_dns) | Public DNS name of the instance (empty for private-only instances). |
| <a name="output_public_ip"></a> [public\_ip](#output\_public\_ip) | Public IPv4 address (the Elastic IP when allocate\_eip = true, otherwise the auto-assigned public IP). |
| <a name="output_rune_login_command"></a> [rune\_login\_command](#output\_rune\_login\_command) | Ready-to-paste `rune login` command. Empty when bootstrap = false. |
| <a name="output_security_group_id"></a> [security\_group\_id](#output\_security\_group\_id) | ID of the module-created security group (empty when create\_security\_group = false). |
<!-- END_TF_DOCS -->
