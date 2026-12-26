# ignore_changes keeps Terraform from replacing an instance, and with it all data on
# it, when only what the first boot runs has changed.
#
# A mocked provider never plans a replacement, so these compare the values that
# would cause one. A comparison of the instance's id would always pass.

mock_provider "aws" {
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

run "a_new_version_keeps_the_instance" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.154"
    ami_id       = "ami-2"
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
}
