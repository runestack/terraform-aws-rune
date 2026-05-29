# Minimal example

Provisions a single worker EC2 instance in the default VPC with
default ports open to the public internet.

```bash
export AWS_PROFILE=my-profile          # or AWS_ACCESS_KEY_ID / ...
export TF_VAR_region="eu-west-2"
export TF_VAR_key_name="my-keypair"

terraform init
terraform apply
```

After apply, bootstrap manually (Ubuntu AMIs use the `ubuntu` user):

```bash
ssh ubuntu@$(terraform output -raw public_ip) 'sudo rune admin bootstrap --out-file /tmp/rune-admin.token; sudo chmod 644 /tmp/rune-admin.token'
scp ubuntu@$(terraform output -raw public_ip):/tmp/rune-admin.token ./rune-admin.token
rune login dev --server $(terraform output -raw grpc_endpoint) --token-file ./rune-admin.token
```

For a fully automated bootstrap, see `../with-bootstrap/`.
