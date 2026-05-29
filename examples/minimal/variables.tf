variable "region" {
  type        = string
  description = "AWS region to deploy into."
  default     = "eu-west-2"
}

variable "key_name" {
  type        = string
  description = "Name of an EC2 key pair already present in the target region."
}
