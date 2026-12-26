# The installer comes from the tag in rune_version, so only a full release tag
# that has the fix for GHSA-gx7f-hvxj-966q is accepted.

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
}

run "default_is_dev_153_from_its_tag" {
  command = plan
  assert {
    condition     = var.rune_version == "v0.0.1-dev.153"
    error_message = "The default rune_version isn't v0.0.1-dev.153."
  }
  assert {
    condition     = strcontains(local.user_data, "https://raw.githubusercontent.com/runestack/rune/refs/tags/v0.0.1-dev.153/scripts/install-server.sh")
    error_message = "The installer doesn't come from the release's tag."
  }
  assert {
    condition     = strcontains(local.user_data, "--version \"v0.0.1-dev.153\"")
    error_message = "The installer isn't told the release."
  }
  assert {
    condition     = !strcontains(local.user_data, "/master/") && !strcontains(local.user_data, "/dev/scripts")
    error_message = "The installer comes from a branch."
  }
  assert {
    condition     = strcontains(local.user_data, "SupplementaryGroups=disk")
    error_message = "runed doesn't get the disk group, which block volumes need."
  }
}

run "refuses_master" {
  command = plan
  variables {
    rune_version = "master"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_dev" {
  command = plan
  variables {
    rune_version = "dev"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_latest" {
  command = plan
  variables {
    rune_version = "latest"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_empty" {
  command = plan
  variables {
    rune_version = ""
  }
  expect_failures = [aws_instance.this]
}

run "refuses_v0_0_1_dev_46" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.46"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_v0_0_1_dev_152" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.152"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_a_path" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.153/../../master"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_leading_zeros" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.0153"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_leading_zeros_in_the_version" {
  command = plan
  variables {
    rune_version = "v00.0.1-dev.1"
  }
  expect_failures = [aws_instance.this]
}

run "refuses_another_label" {
  command = plan
  variables {
    rune_version = "v0.1.0-test.1"
  }
  expect_failures = [aws_instance.this]
}

run "accepts_v0_0_1_dev_154" {
  command = plan
  variables {
    rune_version = "v0.0.1-dev.154"
  }
  assert {
    condition     = strcontains(local.user_data, "/refs/tags/v0.0.1-dev.154/scripts/install-server.sh")
    error_message = "The installer doesn't come from the release's tag."
  }
}
