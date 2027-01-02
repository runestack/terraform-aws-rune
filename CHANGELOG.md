# Changelog

All notable changes to this module are documented here. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versioning follows [SemVer](https://semver.org/).

This module is pre-1.0 and tracks Rune's own pre-1.0 development.
Breaking changes can land on any minor bump (`0.x.0`) until
`v1.0.0`. Patch bumps (`0.x.y`) stay backwards-compatible.

## [Unreleased]

## [0.1.0] - 2027-01-02

A minor version, because it breaks configurations that pin an older
`rune_version`. So a constraint such as `~> 0.0.1` doesn't pick it up,
nor this security fix: use `~> 0.1.0`.

### Security
- New instances get v0.0.1-dev.155 by default, instead of v0.0.1-dev.46, and
  `rune_version` now has to be v0.0.1-dev.155 or newer. In older releases, a
  service's secret or configmap mount could write files outside its directory
  (GHSA-gx7f-hvxj-966q), snapshots of local volumes could read data from outside
  the volume (GHSA-gj8v-9w99-hx4v), or the server's memory could be used up over
  the network (GHSA-vp52-pcj8-j9qc, in gRPC).
- The installer comes from the tag in `rune_version`, not from rune's
  `master` branch, which holds an installer from November 2025. So
  `rune_version` has to be a full release tag such as `v0.0.1-dev.155`.

### Changed
- runed now runs as the `rune` user, from the unit the installer writes,
  as on any other Rune server. The runefile stays at
  `/etc/rune/runefile.toml`, and `runed_environment` is still read from
  `/etc/rune/runed.env`, now through a drop-in.
- The bootstrap step connects to `grpc_port`, also when it isn't 7863.
- runed gets the `disk` group through that drop-in, so that it can format
  and mount block volumes as the `rune` user.

**Breaking:** a configuration that sets `rune_version` to an older
release, or to a branch, no longer plans, also when its instance exists
already. Set it to v0.0.1-dev.155 or newer. That doesn't touch an
existing instance: it ignores user data changes, so with the default
`rune_version` a plan after updating the module shows nothing new for
it. The README's upgrade table says how to upgrade one.

### Fixed
- Quotes, backslashes and line breaks in `docker_registries`, for example in a
  password, no longer give a runefile that runed can't read.
  Remove escapes you added for this, and quotes around the keys of `data`: the module
  adds them itself now.
- `runed_environment` values reach runed unchanged. systemd used to drop
  backslashes and surrounding quotes. Remove quotes you added for systemd:
  they are now part of the value. Line breaks are refused.
- `http_endpoint` names an address that answers. Without TLS, runed
  serves the dashboard and the HTTP API on `127.0.0.1` only, so the output is
  now `http://127.0.0.1:<http_port>`, for use through an SSH tunnel.
- The README no longer says that `-replace` of the bootstrap step makes a new
  admin token. runed refuses a second bootstrap, so that apply failed. It now
  shows how to replace the token with the `rune` CLI.
- `grpc_port`, `http_port` and `extra_inbound_tcp_ports` must be whole numbers from
  1 to 65535.
- When the bootstrap step fails, it says where to look for the token and how to stop
  Terraform from repeating the step.
- With `bootstrap = true` and no Elastic IP, a stopped instance no longer makes every plan
  fail.
- A changed `key_name` no longer replaces the instance, which deleted all data on it.
  It only affects new instances.
- A changed `subnet_id` no longer replaces the instance, and neither does another order
  of the account's default subnets.
- An apply while the instance is stopped no longer replaces it, which deleted all data on
  it. That happened without an Elastic IP, because a stopped instance has no public
  address. A changed `associate_public_ip_address` only affects new instances now.
- A `vpc_id` or `subnet_id` of another VPC than the instance's is refused when planning.
  Applying it deleted the rules of the instance's security group and then failed, so nothing
  reached the instance anymore. If that happened to you, apply the old value again.
- An apply no longer removes the tags Rune finds its EBS volumes by. If you used 0.0.1 with
  the `aws-ebs` storage driver, look for volumes without them: see "Volumes that Rune
  created" in the README.

## [0.0.1] - 2026-05-29

### Added
- Initial public release. Port of `terraform-digitalocean-rune` to
  AWS EC2.
- Single-instance provisioning: `aws_instance`, security group,
  optional Elastic IP, optional IAM instance profile.
- Cloud-init installs `runed` via the upstream installer pinned to
  `var.rune_version` (default `v0.0.1-dev.46`) and renders a
  templated `/etc/rune/runefile.toml`.
- `node_role` toggle between `edge` (binds :80/:443, runs ACME) and
  `worker`.
- AMI auto-lookup for the latest Canonical Ubuntu 24.04 LTS (noble)
  x86_64 image, overridable via `var.ami_id`.
- IAM instance profile created by default with
  `AmazonEC2ContainerRegistryReadOnly` attached, so
  `docker_registries` `auth_type = "ecr"` works with no stored
  credentials. Bring your own profile via `var.iam_instance_profile`
  or disable with `var.create_iam_instance_profile = false`.
- IMDSv2 required (`http_tokens = "required"`) and an encrypted
  gp3 root volume by default.
- `lifecycle { ignore_changes = [user_data, ami] }` on the instance
  so a `rune_version` bump (or a new upstream Ubuntu AMI publish)
  does not trigger a destroy/recreate that would wipe
  `/var/lib/rune`. In-place upgrades happen out-of-band via
  `scripts/upgrade-server.sh`.
- Optional `bootstrap = true` flow: SSHes in (as `ubuntu` by
  default), runs `sudo rune admin bootstrap`, copies the token to
  disk, outputs the ready-to-paste `rune login` command.
- `docker_registries` and `runed_environment` inputs matching the
  DigitalOcean module's shapes and validations.
- Examples: `minimal`, `edge-with-tls`, `with-bootstrap`.

[Unreleased]: https://github.com/runestack/terraform-aws-rune/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/runestack/terraform-aws-rune/releases/tag/v0.1.0
[0.0.1]: https://github.com/runestack/terraform-aws-rune/releases/tag/v0.0.1
