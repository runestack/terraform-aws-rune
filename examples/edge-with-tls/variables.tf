variable "region" {
  type    = string
  default = "eu-west-2"
}

variable "key_name" {
  type        = string
  description = "Name of an EC2 key pair already present in the target region."
}

variable "environment" {
  type    = string
  default = "edge"
}

variable "acme_email" {
  type        = string
  description = "Required: Let's Encrypt account email."
}
