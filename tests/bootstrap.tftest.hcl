# A bootstrapped instance that is stopped has no public address, and must still plan.

mock_provider "aws" {
  mock_data "aws_vpc" {
    defaults = { id = "vpc-1" }
  }
  mock_data "aws_subnet" {
    defaults = { vpc_id = "vpc-1" }
  }
  override_data {
    target = data.aws_subnets.default
    values = { ids = ["subnet-1"] }
  }
  override_data {
    target = data.aws_iam_policy_document.assume
    values = { json = "{}" }
  }
}

variables {
  bootstrap_ssh_private_key = "unused"
  key_name                  = "test"
  ami_id                    = "ami-1"
}

mock_provider "null" {}

run "a_stopped_instance" {
  override_resource {
    target = aws_instance.this
    values = { public_ip = "" }
  }
  assert {
    condition     = output.public_ip == ""
    error_message = "The instance has an address, so this test shows nothing."
  }
}

run "plans_with_bootstrap" {
  command = plan
  variables {
    bootstrap = true
  }
}

run "refuses_bootstrap_without_a_public_address" {
  command = plan
  variables {
    bootstrap                   = true
    associate_public_ip_address = false
  }
  expect_failures = [null_resource.bootstrap]
}
