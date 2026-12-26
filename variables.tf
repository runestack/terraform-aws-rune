# ---------------------------------------------------------------
# Required
# ---------------------------------------------------------------

variable "key_name" {
  type        = string
  description = "Name of an existing EC2 key pair to install on the instance. Required so cloud-init / bootstrap can reach the host over SSH."
  validation {
    condition     = length(var.key_name) > 0
    error_message = "key_name must be a non-empty EC2 key pair name."
  }
}

# ---------------------------------------------------------------
# Naming + placement
#
# NOTE: the AWS *region* is taken from the provider configuration,
# not a module variable — modules should not configure providers.
# Set it on the `aws` provider block in the calling config (or via
# AWS_REGION / AWS_DEFAULT_PROFILE).
# ---------------------------------------------------------------

variable "name" {
  type        = string
  description = "Instance name. When empty, defaults to 'rune-<environment>'. Also used as the Name tag, the security-group / IAM name prefixes, and the default bootstrap CLI context name."
  default     = ""
}

variable "environment" {
  type        = string
  description = "Environment label used in the instance name and tags (e.g. 'dev', 'prod')."
  default     = "dev"
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type. Edge nodes terminating ACME-signed traffic should be at least 2 vCPU / 4 GB (t3.medium)."
  default     = "t3.medium"
}

variable "ami_id" {
  type        = string
  description = "AMI ID to launch. When empty, the module looks up the most recent Canonical Ubuntu 24.04 LTS (noble) x86_64 image. Override for a custom or ARM image (pair with a Graviton instance_type)."
  default     = ""
}

variable "tags" {
  type        = map(string)
  description = "Extra tags applied to all resources. The module always adds 'Name', 'rune = true', and 'rune-environment = <environment>'."
  default     = {}
}

# ---------------------------------------------------------------
# Networking / placement
# ---------------------------------------------------------------

variable "vpc_id" {
  type        = string
  description = "VPC to place the instance and security group in. Empty uses the account's default VPC (or, when subnet_id is set, the subnet's VPC)."
  default     = ""
}

variable "subnet_id" {
  type        = string
  description = "Subnet to launch the instance in. Empty picks a default subnet in the resolved VPC. Use a public subnet (or set allocate_eip) so the node is reachable."
  default     = ""
}

variable "associate_public_ip_address" {
  type        = bool
  description = "Assign an auto-assigned public IP at launch. Ignored when allocate_eip = true (use the EIP instead). Set false for private-only nodes reached over a VPN/bastion. Only affects new instances."
  default     = true
}

variable "allocate_eip" {
  type        = bool
  description = "Allocate and associate an Elastic IP for a stable public address that survives stop/start. The auto-assigned public IP changes on every stop/start, so an EIP is recommended for any node you bootstrap against or point DNS at."
  default     = false
}

variable "root_volume_size" {
  type        = number
  description = "Root EBS volume size in GiB."
  default     = 40
}

variable "root_volume_type" {
  type        = string
  description = "Root EBS volume type (e.g. 'gp3', 'gp2')."
  default     = "gp3"
}

# ---------------------------------------------------------------
# Instance features
# ---------------------------------------------------------------

variable "enable_detailed_monitoring" {
  type        = bool
  description = "Enable EC2 detailed (1-minute) CloudWatch monitoring. Adds cost; basic 5-minute monitoring is free."
  default     = false
}

# ---------------------------------------------------------------
# Security group (firewall)
# ---------------------------------------------------------------

variable "create_security_group" {
  type        = bool
  description = "Create a security group in front of the instance. Disable and pass security_group_ids if you manage security groups externally."
  default     = true
}

variable "security_group_ids" {
  type        = list(string)
  description = "Existing security group IDs to attach. Used as-is when create_security_group = false; appended to the module-created group otherwise."
  default     = []
}

variable "ssh_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach SSH (port 22). Tighten in production."
  default     = ["0.0.0.0/0"]
}

variable "api_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach the rune gRPC + HTTP API ports."
  default     = ["0.0.0.0/0"]
}

variable "ingress_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach :80 and :443 when node_role = 'edge'. Public by default since edge nodes terminate user traffic."
  default     = ["0.0.0.0/0"]
}

variable "extra_inbound_tcp_ports" {
  type        = list(number)
  description = "Additional TCP ports to open inbound (gated by api_allowed_cidrs). Useful while you stand up apps before they sit behind the edge ingress."
  default     = []
  validation {
    condition     = alltrue([for p in var.extra_inbound_tcp_ports : p >= 1 && p <= 65535 && floor(p) == p])
    error_message = "extra_inbound_tcp_ports must be whole numbers from 1 to 65535."
  }
}

# ---------------------------------------------------------------
# IAM instance profile (ECR pull credentials, etc.)
#
# An instance profile lets runed mint short-lived ECR pull tokens
# with no stored credentials — this is the AWS-native counterpart
# to docker_registries[*].auth_type = "ecr".
# ---------------------------------------------------------------

variable "iam_instance_profile" {
  type        = string
  description = "Name of an existing IAM instance profile to attach. When set, the module does NOT create a role/profile (create_iam_instance_profile is ignored)."
  default     = ""
}

variable "create_iam_instance_profile" {
  type        = bool
  description = "Create an IAM role + instance profile for the node. Ignored when iam_instance_profile is set."
  default     = true
}

variable "enable_ecr_access" {
  type        = bool
  description = "Attach AmazonEC2ContainerRegistryReadOnly to the created role so runed can pull from ECR via the instance role (docker_registries auth_type = 'ecr'). Only applies when the module creates the profile."
  default     = true
}

variable "additional_iam_policy_arns" {
  type        = list(string)
  description = "Extra IAM policy ARNs to attach to the created role (e.g. SSM, CloudWatch agent). Only applies when the module creates the profile."
  default     = []
}

# ---------------------------------------------------------------
# Rune installation
# ---------------------------------------------------------------

variable "rune_version" {
  type        = string
  description = "Rune release to install on first boot, as a full tag, v0.0.1-dev.153 or newer. The installer comes from the same tag. The instance ignores user data changes after creation (see lifecycle block in main.tf), so changing this affects new instances only; to upgrade an existing instance, run that release's scripts/upgrade-server.sh on it."
  default     = "v0.0.1-dev.153"
}

# ---------------------------------------------------------------
# Rune runtime config (rendered into /etc/rune/runefile.toml)
# ---------------------------------------------------------------

variable "node_role" {
  type        = string
  description = "Rune node role. 'edge' nodes bind :80/:443 and run the ACME orchestrator; 'worker' nodes only run services."
  default     = "edge"
  validation {
    condition     = contains(["edge", "worker"], var.node_role)
    error_message = "node_role must be 'edge' or 'worker'."
  }
}

variable "grpc_port" {
  type        = number
  description = "Port for the rune gRPC API."
  default     = 7863
  validation {
    condition     = var.grpc_port >= 1 && var.grpc_port <= 65535 && floor(var.grpc_port) == var.grpc_port
    error_message = "grpc_port must be a whole number from 1 to 65535."
  }
}

variable "http_port" {
  type        = number
  description = "Port for the rune HTTP API."
  default     = 7861
  validation {
    condition     = var.http_port >= 1 && var.http_port <= 65535 && floor(var.http_port) == var.http_port
    error_message = "http_port must be a whole number from 1 to 65535."
  }
}

variable "cluster_cidr" {
  type        = string
  description = "Cluster CIDR used by the rune networking layer for service IPs."
  default     = "10.96.0.0/16"
}

variable "log_level" {
  type        = string
  description = "Log level (debug, info, warn, error)."
  default     = "info"
}

variable "log_format" {
  type        = string
  description = "Log format (text or json)."
  default     = "text"
}

variable "metrics_addr" {
  type        = string
  description = "Address for the Prometheus metrics endpoint. Default binds to loopback only; expose by setting to ':9100' AND opening the port via extra_inbound_tcp_ports."
  default     = "127.0.0.1:9100"
}

variable "acme_email" {
  type        = string
  description = "Contact email for Let's Encrypt account registration. Required when node_role = 'edge' and you intend to use tls.mode = auto/acme on services."
  default     = ""
  validation {
    condition     = var.acme_email == "" || can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.acme_email))
    error_message = "acme_email must be a valid email address or empty."
  }
}

# ---------------------------------------------------------------
# Docker registry credentials (rendered into [[docker.registries]])
# Shape mirrors terraform-digitalocean-rune; see that module's
# variables.tf for the long-form documentation of each shape.
#
# On AWS the cleanest path for ECR is auth_type = "ecr" with the
# region set: leave create_iam_instance_profile + enable_ecr_access
# at their defaults and runed mints pull tokens from the instance
# role — no credentials in state or on disk.
# ---------------------------------------------------------------

variable "docker_registries" {
  type = list(object({
    name      = string
    registry  = string
    auth_type = optional(string, "basic")
    username  = optional(string, "")
    password  = optional(string, "")
    token     = optional(string, "")
    region    = optional(string, "")

    from_secret           = optional(string, "")
    from_secret_namespace = optional(string, "")
    bootstrap             = optional(bool, false)
    manage                = optional(string, "")
    immutable             = optional(bool, false)
    data                  = optional(map(string), {})
  }))
  description = "Private Docker registries rendered into [[docker.registries]] in runefile.toml. Three shapes: (1) from_secret reference to an externally-managed Rune Secret — runed infers auth_type from the secret's keys; (2) from_secret + bootstrap = true + data = { ... } — runed creates/updates the secret on first start using env-expanded values supplied via var.runed_environment; (3) inline username/password/token rendered as plaintext into the runefile (demo use only). For ECR prefer auth_type = 'ecr' + region, backed by the instance role. In username, password, token and data, runed replaces $NAME and $${NAME} with environment variables: put a value that contains a $ into runed_environment and refer to it by name. These values are part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials that can only read the registry, or create the Rune Secret yourself and refer to it with from_secret."
  default     = []
  sensitive   = true
  validation {
    condition = alltrue([
      for r in var.docker_registries : contains(["basic", "token", "ecr"], r.auth_type)
    ])
    error_message = "Each docker_registries[*].auth_type must be 'basic', 'token', or 'ecr'."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.auth_type != "basic" || r.from_secret != "" || (r.username != "" && r.password != "")
    ])
    error_message = "docker_registries entries with auth_type = 'basic' require either from_secret or both username and password."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.auth_type != "token" || r.from_secret != "" || r.token != ""
    ])
    error_message = "docker_registries entries with auth_type = 'token' require either from_secret or a non-empty token."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.auth_type != "ecr" || r.region != ""
    ])
    error_message = "docker_registries entries with auth_type = 'ecr' require an AWS region."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.manage == "" || contains(["create", "update", "ignore"], r.manage)
    ])
    error_message = "docker_registries[*].manage must be one of 'create', 'update', 'ignore' (or empty for the default)."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      !r.bootstrap || (r.from_secret != "" && length(r.data) > 0)
    ])
    error_message = "docker_registries entries with bootstrap = true require both from_secret and a non-empty data map."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.from_secret != "" || r.from_secret_namespace == ""
    ])
    error_message = "docker_registries[*].from_secret_namespace can only be set when from_secret is also set."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      r.from_secret == "" || (r.username == "" && r.password == "" && r.token == "")
    ])
    error_message = "docker_registries entries with from_secret set must NOT also set username/password/token — credentials live inside the Rune Secret. Use the data map (with bootstrap = true) to seed the secret instead."
  }
  validation {
    condition = alltrue([
      for r in var.docker_registries :
      length(r.data) == 0 || r.bootstrap
    ])
    error_message = "docker_registries[*].data is the bootstrap seed for fromSecret creation and is ignored at runtime. Set bootstrap = true if you want runed to create/update the secret, otherwise drop the data block and create the secret with `rune create secret`."
  }
}

variable "runed_environment" {
  type        = map(string)
  description = "Environment variables exported to the runed process via /etc/rune/runed.env (referenced by the systemd unit's EnvironmentFile). Use for secrets consumed by runefile bootstrap blocks (e.g. GHCR_PAT for a registry's bootstrap data map). Pass via TF_VAR_runed_environment or a sensitive tfvars file; values are written to the instance's filesystem with mode 0600. They are also part of the instance's user data, which isn't secret: services on the instance can read it. Use credentials with as few rights as possible."
  default     = {}
  sensitive   = true
  validation {
    condition = alltrue([
      for k, v in var.runed_environment :
      can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k)) && !can(regex("[\\r\\n]", v))
    ])
    error_message = "runed_environment needs names of letters, digits and underscores, and values without line breaks."
  }
}

# ---------------------------------------------------------------
# Optional in-module bootstrap
# ---------------------------------------------------------------

variable "bootstrap" {
  type        = bool
  description = "When true, the module SSHes into the instance after cloud-init finishes, runs `rune admin bootstrap`, copies the token to local disk, and outputs a `rune login` command."
  default     = false
}

variable "bootstrap_ssh_user" {
  type        = string
  description = "SSH user for the bootstrap step. AWS Ubuntu AMIs use 'ubuntu'; Amazon Linux uses 'ec2-user'."
  default     = "ubuntu"
}

variable "bootstrap_ssh_private_key" {
  type        = string
  description = "PEM-encoded SSH private key matching key_name. Sensitive. Required when bootstrap = true."
  default     = ""
  sensitive   = true
}

variable "bootstrap_token_path" {
  type        = string
  description = "Local path where the bootstrap admin token is written. Relative paths resolve against the consuming Terraform working directory. Don't change it once the instance exists: that repeats the bootstrap, which the instance refuses."
  default     = "rune-admin.token"
}

variable "bootstrap_namespace" {
  type        = string
  description = "Default namespace baked into the emitted `rune login` command."
  default     = "default"
}

variable "bootstrap_context_name" {
  type        = string
  description = "CLI context name used in the emitted `rune login` command. Defaults to the instance name when unset."
  default     = ""
}

variable "bootstrap_wait_timeout" {
  type        = string
  description = "How long to wait for the runed gRPC port to come up before bootstrapping. Format: '<n>m' or '<n>s'."
  default     = "10m"
}
