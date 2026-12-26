# ignore_changes keeps Terraform from replacing an instance, and with it all data on
# it, when the version, the SSH key, the image, the subnet or the public address changes, and
# from removing the tags Rune finds its volumes by.
#
# A mocked provider never plans a replacement, so these compare the values that
# would cause one. A comparison of the instance's id would always pass.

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
  key_name = "test"
  ami_id   = "ami-1"
}

run "first_apply" {
}

run "changed_variables_keep_the_instance" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.154"
    key_name     = "other"
    ami_id       = "ami-2"
    subnet_id    = "subnet-2"

    associate_public_ip_address = false

    tags = { team = "a" }
  }
  assert {
    condition     = strcontains(local.user_data, "v0.0.1-dev.154")
    error_message = "The new version isn't in the new user data, so this test shows nothing."
  }
  assert {
    condition     = strcontains(aws_instance.this.user_data, "v0.0.1-dev.153") && !strcontains(aws_instance.this.user_data, "v0.0.1-dev.154")
    error_message = "New user data would replace the instance."
  }
  assert {
    condition     = aws_instance.this.ami == "ami-1"
    error_message = "A new image would replace the instance."
  }
  assert {
    condition     = aws_instance.this.key_name == "test"
    error_message = "A new SSH key would replace the instance."
  }
  assert {
    condition     = aws_instance.this.subnet_id == "subnet-1"
    error_message = "Another subnet would replace the instance."
  }
  assert {
    condition     = aws_instance.this.associate_public_ip_address
    error_message = "A public address that is gone, as on a stopped instance, would replace it."
  }
  assert {
    condition     = aws_instance.this.tags.team == "a"
    error_message = "The instance doesn't get the new tag, so the next check shows nothing."
  }
  assert {
    condition     = !contains(keys(aws_instance.this.volume_tags), "team")
    error_message = "Terraform sets the tags of the attached volumes, which removes Rune's own."
  }
}

# Both also change the tags. With a real provider the instance always has a
# planned change here, because its security group is replaced.
run "refuses_another_vpc" {
  command = plan
  variables {
    vpc_id = "vpc-2"
    tags   = { team = "b" }
  }
  expect_failures = [output.security_group_id]
}

run "refuses_a_subnet_in_another_vpc" {
  command = plan
  variables {
    subnet_id = "subnet-3"
    tags      = { team = "b" }
  }
  override_data {
    target = data.aws_subnet.selected
    values = { vpc_id = "vpc-2" }
  }
  expect_failures = [output.security_group_id]
}

run "leaves_other_security_groups_alone" {
  command = plan
  variables {
    vpc_id                = "vpc-2"
    create_security_group = false
    security_group_ids    = ["sg-1"]
  }
}
