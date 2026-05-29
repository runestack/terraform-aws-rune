# Changelog

All notable changes to this module are documented here. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/);
versioning follows [SemVer](https://semver.org/).

This module is pre-1.0 and tracks Rune's own pre-1.0 development.
Breaking changes can land on any minor bump (`0.x.0`) until
`v1.0.0`. Patch bumps (`0.x.y`) stay backwards-compatible.

## [Unreleased]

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

[Unreleased]: https://github.com/runestack/terraform-aws-rune/compare/v0.0.1...HEAD
[0.0.1]: https://github.com/runestack/terraform-aws-rune/releases/tag/v0.0.1
