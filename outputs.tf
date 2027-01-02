output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.this.id
}

output "instance_name" {
  description = "Instance Name tag (var.name when set, otherwise 'rune-<environment>')."
  value       = local.name
}

output "public_ip" {
  description = "Public IPv4 address (the Elastic IP when allocate_eip = true, otherwise the auto-assigned public IP)."
  value       = local.public_ip
}

output "public_dns" {
  description = "Public DNS name of the instance (empty for private-only instances)."
  value       = aws_instance.this.public_dns
}

output "private_ip" {
  description = "Private IPv4 address of the instance."
  value       = aws_instance.this.private_ip
}

output "grpc_endpoint" {
  description = "Address to point the rune CLI `--server` flag at."
  value       = "${local.public_ip}:${var.grpc_port}"
}

output "http_endpoint" {
  description = "URL of the dashboard and the HTTP API. runed serves them on the instance's own 127.0.0.1 only: open an SSH tunnel first (see Dashboard in the README)."
  value       = "http://127.0.0.1:${var.http_port}"
}

output "security_group_id" {
  description = "ID of the module-created security group (empty when create_security_group = false)."
  value       = var.create_security_group ? aws_security_group.this[0].id : ""

  # A security group can't move to another VPC. Terraform would delete the rules
  # of the old one, create a new one, and then fail to attach it, because the
  # instance stays in its VPC: nothing would reach the instance anymore. This
  # stops such a plan before it changes anything.
  precondition {
    condition     = !var.create_security_group || try(data.aws_subnet.instance[0].vpc_id == local.vpc_id, false)
    error_message = "The instance's subnet is in ${try(data.aws_subnet.instance[0].vpc_id, "another VPC")}, but vpc_id or subnet_id names ${local.vpc_id}. An existing instance can't move to another VPC: set the old value again, or replace the instance, which deletes all data on it."
  }
}

output "iam_role_name" {
  description = "Name of the created IAM role (empty when an existing instance profile is used or none is created)."
  value       = local.create_profile ? aws_iam_role.this[0].name : ""
}

output "iam_instance_profile_name" {
  description = "Name of the instance profile attached to the node (created or pre-existing; empty when none)."
  value       = local.instance_profile_name == null ? "" : local.instance_profile_name
}

output "eip_allocation_id" {
  description = "Allocation ID of the Elastic IP (empty when allocate_eip = false)."
  value       = var.allocate_eip ? aws_eip.this[0].id : ""
}

# --- Bootstrap outputs (empty when bootstrap = false) ---

output "bootstrap_token_path" {
  description = "Local path where the admin bootstrap token was written. Empty when bootstrap = false."
  value       = var.bootstrap ? abspath(var.bootstrap_token_path) : ""
}

output "rune_login_command" {
  description = "Ready-to-paste `rune login` command. Empty when bootstrap = false."
  value       = var.bootstrap ? local.rune_login_command : ""
}
