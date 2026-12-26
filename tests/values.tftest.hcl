# Values with characters that TOML, systemd or a shell reads specially.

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

run "escapes_registry_credentials" {
  command = plan
  variables {
    docker_registries = [
      { name = "a", registry = "a.example", username = "u\"1", password = "p\"q\\r\ns\u007f" },
      { name = "b", registry = "b.example", from_secret = "s", bootstrap = true, data = { ".dockerconfigjson" = "$${CFG}", "k\"1" = "v\"1" } },
      { name = "c", registry = "c.example", auth_type = "token", token = "t\"1" },
    ]
  }
  assert {
    condition     = strcontains(local.runefile, "password = \"p\\\"q\\\\r\\ns\\u007f\"")
    error_message = "The password isn't escaped."
  }
  assert {
    condition     = strcontains(local.runefile, "username = \"u\\\"1\"") && strcontains(local.runefile, "token = \"t\\\"1\"")
    error_message = "The username or the token isn't escaped."
  }
  assert {
    condition     = strcontains(local.runefile, "\"k\\\"1\" = \"v\\\"1\"")
    error_message = "A key or a value of data isn't escaped."
  }
  assert {
    condition     = strcontains(local.runefile, "\".dockerconfigjson\" = \"$${CFG}\"")
    error_message = "The key isn't quoted, or the reference to the environment is changed."
  }
}

run "quotes_the_environment" {
  command = plan
  variables {
    runed_environment = { A = "p\"q\\r$s`t'u v" }
  }
  assert {
    condition     = strcontains(local.user_data, "A=\"p\\\"q\\\\r\\$s\\`t'u v\"\n")
    error_message = "The value isn't quoted the way systemd reads it."
  }
  assert {
    condition     = strcontains(local.user_data, "\nEnvironmentFile=-/etc/rune/runed.env\n")
    error_message = "runed's unit doesn't read the environment file."
  }
}

run "refuses_line_breaks_in_the_environment" {
  command = plan
  variables {
    runed_environment = { A = "1\n2" }
  }
  expect_failures = [var.runed_environment]
}

run "refuses_a_carriage_return_in_the_environment" {
  command = plan
  variables {
    runed_environment = { A = "1\r2" }
  }
  expect_failures = [var.runed_environment]
}

run "refuses_a_name_that_is_no_variable" {
  command = plan
  variables {
    runed_environment = { "A B" = "1" }
  }
  expect_failures = [var.runed_environment]
}

run "quotes_the_login_command_only_where_needed" {
  command = plan
  variables {
    bootstrap_context_name = "it's mine"
    bootstrap_namespace    = "default"
  }
  assert {
    condition     = local.rune_login_args[0] == "'it'\\''s mine'" && local.rune_login_args[2] == "default"
    error_message = "The login command isn't quoted for a shell."
  }
}
