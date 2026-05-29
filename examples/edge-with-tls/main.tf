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

# Edge node terminating ACME-managed TLS for one or more services
# whose `expose.host` resolves to the instance's IP. An Elastic IP
# is allocated so the address survives stop/start and DNS stays
# valid.
module "rune" {
  source = "../.."

  environment = var.environment
  key_name    = var.key_name

  node_role    = "edge"
  acme_email   = var.acme_email
  allocate_eip = true
}

output "public_ip" { value = module.rune.public_ip }
output "grpc_endpoint" { value = module.rune.grpc_endpoint }

output "next_steps" {
  value = <<-EOT
    1. Point your DNS A record at: ${module.rune.public_ip}
    2. Wait for cloud-init: ssh ubuntu@${module.rune.public_ip} 'tail -f /var/log/user-data.log'
    3. Bootstrap:           ssh ubuntu@${module.rune.public_ip} 'sudo rune admin bootstrap --out-file /tmp/rune-admin.token'
    4. Login + cast a service with expose.host + tls.mode = auto.
  EOT
}
