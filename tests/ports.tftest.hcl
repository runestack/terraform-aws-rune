# Only real ports get a firewall rule.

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
}

run "accepts_the_first_and_the_last_port" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [1, 65535]
  }
}

run "refuses_extra_port_0" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [8080, 0]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_extra_port_65536" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [65536]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_half_a_port" {
  command = plan
  variables {
    extra_inbound_tcp_ports = [80.5]
  }
  expect_failures = [var.extra_inbound_tcp_ports]
}

run "refuses_grpc_port_0" {
  command = plan
  variables {
    grpc_port = 0
  }
  expect_failures = [var.grpc_port]
}

run "refuses_http_port_0" {
  command = plan
  variables {
    http_port = 0
  }
  expect_failures = [var.http_port]
}
