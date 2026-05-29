terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.40, < 6.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# Edge node + auto-bootstrap. After `terraform apply`, the admin
# token is on disk and `terraform output rune_login_command` prints
# a ready-to-paste login.
#
# When ecr_registry is set, runed pulls from that ECR registry
# using the instance role — no stored credentials. The module's
# default IAM instance profile (with AmazonEC2ContainerRegistryReadOnly)
# is what makes auth_type = "ecr" work with zero secrets in state.
module "rune" {
  source = "../.."

  environment = "demo"
  key_name    = var.key_name

  node_role    = "edge"
  acme_email   = var.acme_email
  allocate_eip = true

  bootstrap                 = true
  bootstrap_ssh_private_key = var.ssh_private_key
  bootstrap_token_path      = "${path.cwd}/rune-admin.token"
  bootstrap_namespace       = "default"

  # IAM instance profile + ECR read access are on by default, so an
  # ECR registry needs no credentials — runed mints pull tokens from
  # the instance role at pull time.
  docker_registries = var.ecr_registry == "" ? [] : [
    {
      name      = "ecr"
      registry  = var.ecr_registry
      auth_type = "ecr"
      region    = var.region
    }
  ]
}

output "public_ip" { value = module.rune.public_ip }
output "rune_login_command" { value = module.rune.rune_login_command }
output "bootstrap_token_path" { value = module.rune.bootstrap_token_path }
