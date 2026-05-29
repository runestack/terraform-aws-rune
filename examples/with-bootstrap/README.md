# Edge node with automated bootstrap

```bash
export AWS_PROFILE=my-profile
export TF_VAR_region="eu-west-2"
export TF_VAR_key_name="my-keypair"
export TF_VAR_acme_email="ops@example.com"
export TF_VAR_ssh_private_key="$(cat ~/.ssh/id_ed25519)"

# Optional: pull from a private ECR registry via the instance role.
export TF_VAR_ecr_registry="123456789012.dkr.ecr.eu-west-2.amazonaws.com"

terraform init
terraform apply
```

`ssh_private_key` is the PEM contents themselves — passed in
directly so the example stays evaluable by `tflint` and other
static checkers (which can't read files outside the config).

When apply finishes:

```bash
$(terraform output -raw rune_login_command)
rune whoami
```

The admin token sits at the path printed by
`terraform output -raw bootstrap_token_path` (mode 0600). Treat it
like a root password.

## ECR pulls with no stored credentials

This is the AWS-native registry story. The module creates an IAM
instance profile and attaches `AmazonEC2ContainerRegistryReadOnly`
by default (`create_iam_instance_profile` + `enable_ecr_access`).
The rendered runefile carries only:

```toml
[[docker.registries]]
name     = "ecr"
registry = "123456789012.dkr.ecr.eu-west-2.amazonaws.com"

  [docker.registries.auth]
  type   = "ecr"
  region = "eu-west-2"
```

No access keys, no tokens — runed calls `ecr:GetAuthorizationToken`
through the instance role at pull time and the short-lived token
never touches Terraform state or disk. IMDSv2 is required on the
instance (`http_tokens = "required"`).

To use an ECR registry in another account, attach a cross-account
pull policy via `additional_iam_policy_arns` or grant the role in
the registry's repository policy.

## Re-bootstrap

If you need to rotate the admin token, taint and re-apply:

```bash
terraform apply -replace=module.rune.null_resource.bootstrap[0]
```

This re-runs the SSH bootstrap and overwrites the local token file.
