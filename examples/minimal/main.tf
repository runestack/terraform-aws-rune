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

module "rune" {
  source = "../.."

  environment = "dev"
  key_name    = var.key_name

  # Single worker node — no edge ingress, no ACME.
  node_role = "worker"
}

output "grpc_endpoint" { value = module.rune.grpc_endpoint }
output "public_ip" { value = module.rune.public_ip }
