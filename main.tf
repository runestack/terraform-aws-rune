# ---------------------------------------------------------------
# terraform-aws-rune
#
# Provisions a single EC2 instance running the Rune server
# (`runed`). Cloud-init installs Rune via the upstream installer
# script and writes a runefile.toml shaped by this module's inputs.
#
# Region comes from the `aws` provider, not a module variable.
#
# Optional bootstrap (var.bootstrap = true) SSHes in once the
# instance is reachable, runs `rune admin bootstrap`, copies the
# token locally, and emits the `rune login` command as an output.
# ---------------------------------------------------------------

locals {
  # Whether rune_version is a release tag, v0.0.1-dev.155 or newer. The
  # installer is fetched from that tag, so a branch name or "latest" would run
  # whatever it holds at boot time. Older releases have known vulnerabilities:
  # GHSA-gx7f-hvxj-966q, GHSA-gj8v-9w99-hx4v, and in gRPC GHSA-vp52-pcj8-j9qc.
  # Only the shapes Rune releases, vX.Y.Z with -dev.N or -rc.N or neither, and
  # no leading zeros: anything else names no release and would fail at boot.
  rune_dev_build = try(tonumber(regex("^v0\\.0\\.1-dev\\.(0|[1-9][0-9]*)$", var.rune_version)[0]), null)
  rune_version_ok = (
    local.rune_dev_build != null
    ? coalesce(local.rune_dev_build, 0) >= 155
    : can(regex("^v(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-(dev|rc)\\.(0|[1-9][0-9]*))?$", var.rune_version)) && !startswith(var.rune_version, "v0.0.0")
  )

  name = var.name != "" ? var.name : "rune-${var.environment}"

  base_tags = {
    rune             = "true"
    rune-environment = var.environment
  }
  tags = merge(local.base_tags, var.tags)

  # Sorted KEY=VALUE lines for /etc/rune/runed.env. Sorting keeps
  # the rendered user_data stable across applies when var iteration
  # order differs. The values are quoted, with the four characters escaped
  # that systemd reads specially inside double quotes.
  runed_env_file = join("\n", [
    for k in sort(keys(var.runed_environment)) :
    "${k}=\"${replace(var.runed_environment[k], "/([\"\\\\$`])/", "\\$1")}\""
  ])

  # The user_data script is rendered with module inputs. Cloud-init
  # is at-most-once: changing user_data does NOT re-run on existing
  # instances, so changes here only take effect on a fresh apply.
  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    rune_version      = var.rune_version
    runefile          = local.runefile
    runed_environment = local.runed_env_file
  })

  # jsonencode leaves the DEL character as it is, and TOML allows it only escaped.
  runefile = replace(templatefile("${path.module}/templates/runefile.toml.tftpl", {
    grpc_address      = ":${var.grpc_port}"
    http_address      = ":${var.http_port}"
    cluster_cidr      = var.cluster_cidr
    node_role         = var.node_role
    log_level         = var.log_level
    log_format        = var.log_format
    metrics_addr      = var.metrics_addr
    acme_email        = var.acme_email
    docker_registries = var.docker_registries
  }), "\u007f", "\\u007f")

  # AMI resolution: explicit override wins, otherwise the looked-up
  # Ubuntu 24.04 image.
  ami_id = var.ami_id != "" ? var.ami_id : data.aws_ami.ubuntu[0].id

  # VPC / subnet resolution. Precedence: explicit var.vpc_id, else
  # the VPC of an explicit subnet, else the account default VPC.
  vpc_id = coalesce(
    var.vpc_id,
    try(data.aws_subnet.selected[0].vpc_id, ""),
    try(data.aws_vpc.default[0].id, ""),
  )
  subnet_id = var.subnet_id != "" ? var.subnet_id : try(data.aws_subnets.default[0].ids[0], null)

  # Security groups attached to the instance.
  security_group_ids = concat(
    var.create_security_group ? [aws_security_group.this[0].id] : [],
    var.security_group_ids,
  )

  # IAM instance profile resolution.
  create_profile = var.iam_instance_profile == "" && var.create_iam_instance_profile
  instance_profile_name = var.iam_instance_profile != "" ? var.iam_instance_profile : (
    local.create_profile ? aws_iam_instance_profile.this[0].name : null
  )

  # Stable public address used by bootstrap + outputs: the EIP when
  # allocated, otherwise the instance's auto-assigned public IP.
  public_ip = var.allocate_eip ? try(aws_eip.this[0].public_ip, "") : aws_instance.this.public_ip

  # Inbound rules rendered into the security group. CIDRs are split
  # into v4 / v6 because AWS keeps them in separate attributes.
  ingress_rules = concat(
    [
      { key = "ssh", description = "SSH", port = 22, cidrs = var.ssh_allowed_cidrs },
      { key = "grpc", description = "rune gRPC API", port = var.grpc_port, cidrs = var.api_allowed_cidrs },
      { key = "http", description = "rune HTTP API", port = var.http_port, cidrs = var.api_allowed_cidrs },
    ],
    var.node_role == "edge" ? [
      { key = "ingress-http", description = "edge :80", port = 80, cidrs = var.ingress_allowed_cidrs },
      { key = "ingress-https", description = "edge :443", port = 443, cidrs = var.ingress_allowed_cidrs },
    ] : [],
    [for p in var.extra_inbound_tcp_ports : { key = "extra-${p}", description = "extra ${p}", port = p, cidrs = var.api_allowed_cidrs }],
  )
}

# ---------------------------------------------------------------
# Data sources
# ---------------------------------------------------------------

data "aws_ami" "ubuntu" {
  count       = var.ami_id == "" ? 1 : 0
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd*/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
  filter {
    name   = "root-device-type"
    values = ["ebs"]
  }
}

data "aws_subnet" "selected" {
  count = var.subnet_id != "" ? 1 : 0
  id    = var.subnet_id
}

data "aws_vpc" "default" {
  count   = var.vpc_id == "" && var.subnet_id == "" ? 1 : 0
  default = true
}

data "aws_subnets" "default" {
  count = var.subnet_id == "" ? 1 : 0

  filter {
    name   = "vpc-id"
    values = [local.vpc_id]
  }
  filter {
    name   = "default-for-az"
    values = ["true"]
  }
}

# ---------------------------------------------------------------
# Security group
# ---------------------------------------------------------------

resource "aws_security_group" "this" {
  count       = var.create_security_group ? 1 : 0
  name_prefix = "${local.name}-"
  description = "Rune node ${local.name}"
  vpc_id      = local.vpc_id

  tags = merge(local.tags, { Name = "${local.name}-sg" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_security_group_rule" "ingress" {
  for_each = var.create_security_group ? {
    for r in local.ingress_rules : r.key => r
  } : {}

  type              = "ingress"
  security_group_id = aws_security_group.this[0].id
  description       = each.value.description
  protocol          = "tcp"
  from_port         = each.value.port
  to_port           = each.value.port

  cidr_blocks      = [for c in each.value.cidrs : c if !strcontains(c, ":")]
  ipv6_cidr_blocks = [for c in each.value.cidrs : c if strcontains(c, ":")]
}

resource "aws_security_group_rule" "egress" {
  count             = var.create_security_group ? 1 : 0
  type              = "egress"
  security_group_id = aws_security_group.this[0].id
  description       = "all outbound"
  protocol          = "-1"
  from_port         = 0
  to_port           = 0
  cidr_blocks       = ["0.0.0.0/0"]
  ipv6_cidr_blocks  = ["::/0"]
}

# ---------------------------------------------------------------
# IAM instance profile (optional, ECR pull credentials)
# ---------------------------------------------------------------

data "aws_iam_policy_document" "assume" {
  count = local.create_profile ? 1 : 0

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  count              = local.create_profile ? 1 : 0
  name_prefix        = substr("${local.name}-", 0, 32)
  assume_role_policy = data.aws_iam_policy_document.assume[0].json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "ecr" {
  count      = local.create_profile && var.enable_ecr_access ? 1 : 0
  role       = aws_iam_role.this[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_role_policy_attachment" "additional" {
  for_each   = local.create_profile ? toset(var.additional_iam_policy_arns) : []
  role       = aws_iam_role.this[0].name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "this" {
  count       = local.create_profile ? 1 : 0
  name_prefix = substr("${local.name}-", 0, 32)
  role        = aws_iam_role.this[0].name
  tags        = local.tags
}

# ---------------------------------------------------------------
# Instance
# ---------------------------------------------------------------

resource "aws_instance" "this" {
  ami                         = local.ami_id
  instance_type               = var.instance_type
  key_name                    = var.key_name
  subnet_id                   = local.subnet_id
  vpc_security_group_ids      = local.security_group_ids
  associate_public_ip_address = var.allocate_eip ? null : var.associate_public_ip_address
  iam_instance_profile        = local.instance_profile_name
  monitoring                  = var.enable_detailed_monitoring
  user_data                   = local.user_data

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required" # IMDSv2 only
    # hop limit 2 lets containers (one extra hop past the host)
    # still reach IMDS, e.g. an in-container AWS SDK resolving ECR
    # credentials from the instance role.
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = var.root_volume_type
    encrypted   = true
  }

  tags        = merge(local.tags, { Name = local.name })
  volume_tags = merge(local.tags, { Name = local.name })

  lifecycle {
    # Cloud-init runs at-most-once per instance, so a changed
    # user_data never re-executes on an existing host. Replacing the
    # instance on user_data drift would wipe /var/lib/rune (KEK,
    # BadgerDB store) and any host-local volumes, which is almost
    # never what an operator who just bumped `rune_version` wants —
    # so user_data is ignored and in-place upgrades happen
    # out-of-band via scripts/upgrade-server.sh over SSH.
    #
    # `ami` is ignored too: the data source tracks the *latest*
    # Ubuntu image, so a new Canonical publish would otherwise force
    # a destroy/recreate on the next apply. New instances still
    # launch on the current AMI; existing ones stay put.
    #
    # To deliberately rebuild on a new version/AMI, use
    # `terraform apply -replace=...` or taint the instance.
    # A changed SSH key would replace the instance too. So would another
    # subnet, and without var.subnet_id that is the first of a list whose
    # order AWS doesn't promise.
    #
    # A stopped instance has no public address, unless it is an Elastic IP. The
    # provider then reads associate_public_ip_address as false, and
    # setting it back to true would replace the instance.
    #
    # volume_tags covers every attached volume, also those Rune made. Without
    # this, each apply would remove the tags Rune finds them by. Don't delete
    # the argument above instead: that removes all tags once.
    ignore_changes = [user_data, ami, key_name, subnet_id, associate_public_ip_address, volume_tags]

    precondition {
      condition     = local.rune_version_ok
      error_message = "rune_version must be a release tag, v0.0.1-dev.155 or newer, written in full, such as v0.0.1-dev.155. Raising it changes nothing on an existing instance."
    }
  }
}

# The subnet the instance is really in, for the check in outputs.tf. A condition
# in here would be too late: Terraform then reads the subnet only while applying.
# So would a direct reference to the instance, which another VPC always changes,
# because its security group is replaced. Hence the local.
locals {
  instance_subnet_id = aws_instance.this.subnet_id
}

data "aws_subnet" "instance" {
  count = var.create_security_group ? 1 : 0
  id    = local.instance_subnet_id
}

# ---------------------------------------------------------------
# Elastic IP (optional, stable public address)
# ---------------------------------------------------------------

resource "aws_eip" "this" {
  count    = var.allocate_eip ? 1 : 0
  domain   = "vpc"
  instance = aws_instance.this.id
  tags     = merge(local.tags, { Name = "${local.name}-eip" })
}
