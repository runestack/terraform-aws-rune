variable "region" {
  type    = string
  default = "eu-west-2"
}

variable "key_name" {
  type        = string
  description = "Name of an EC2 key pair already present in the target region."
}

variable "ssh_private_key" {
  type        = string
  description = "PEM-encoded private key matching key_name. Pass via TF_VAR_ssh_private_key=\"$(cat ~/.ssh/id_ed25519)\" or a tfvars file. Read from disk in the caller, not here, so the example stays evaluable by linters."
  sensitive   = true
}

variable "acme_email" {
  type = string
}

# ---------------------------------------------------------------
# Optional: pull from a private ECR registry using the instance
# role. Leave empty to skip the ECR demo.
# ---------------------------------------------------------------

variable "ecr_registry" {
  type        = string
  description = "ECR registry host (e.g. '123456789012.dkr.ecr.eu-west-2.amazonaws.com'). Leave empty to skip the ECR demo."
  default     = ""
}
