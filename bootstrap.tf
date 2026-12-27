# ---------------------------------------------------------------
# Optional bootstrap step.
#
# When var.bootstrap = true, this file:
#   1. Waits for the instance's gRPC port to accept TCP connections
#      (proxy for "cloud-init finished + runed up").
#   2. SSHes in and runs `rune admin bootstrap` to mint a one-time
#      root admin token.
#   3. Pulls the token to the operator's machine via `scp`.
#   4. Emits a `rune login` command as an output for one-paste use.
#
# Implementation mirrors terraform-digitalocean-rune; see that
# module's bootstrap.tf for the design rationale.
# ---------------------------------------------------------------

locals {
  bootstrap_context = var.bootstrap_context_name != "" ? var.bootstrap_context_name : local.name

  # Single quotes only where the shell needs them, so that the command also
  # works as $(terraform output -raw rune_login_command).
  rune_login_args = [
    for a in [local.bootstrap_context, abspath(var.bootstrap_token_path), var.bootstrap_namespace] :
    can(regex("^[A-Za-z0-9_./:@%+=,-]+$", a)) ? a : "'${replace(a, "'", "'\\''")}'"
  ]

  rune_login_command = format(
    "rune login %s --server %s:%d --token-file %s --default-namespace %s",
    local.rune_login_args[0],
    local.public_ip,
    var.grpc_port,
    local.rune_login_args[1],
    local.rune_login_args[2],
  )
}

resource "null_resource" "bootstrap" {
  count = var.bootstrap ? 1 : 0

  triggers = {
    instance_id = aws_instance.this.id
    token_path  = var.bootstrap_token_path
  }

  lifecycle {
    precondition {
      condition     = var.bootstrap_ssh_private_key != ""
      error_message = "bootstrap = true requires bootstrap_ssh_private_key to be set."
    }
    # Not local.public_ip: that is empty while the instance is stopped, also when
    # the bootstrap was done long ago.
    precondition {
      condition     = var.allocate_eip || var.associate_public_ip_address
      error_message = "bootstrap = true requires a reachable public IP. Set associate_public_ip_address = true (default) or allocate_eip = true."
    }
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-eu", "-o", "pipefail", "-c"]
    environment = {
      INSTANCE_IP      = local.public_ip
      SSH_USER         = var.bootstrap_ssh_user
      SSH_KEY_CONTENT  = var.bootstrap_ssh_private_key
      GRPC_PORT        = tostring(var.grpc_port)
      TOKEN_LOCAL_PATH = var.bootstrap_token_path
      WAIT_TIMEOUT     = var.bootstrap_wait_timeout
    }
    command = <<-BOOTSTRAP
      tmpkey=$(mktemp)
      trap 'rm -f "$tmpkey"' EXIT
      printf '%s\n' "$SSH_KEY_CONTENT" > "$tmpkey"
      chmod 600 "$tmpkey"

      ssh_opts=(
        -i "$tmpkey"
        -o StrictHostKeyChecking=no
        -o UserKnownHostsFile=/dev/null
        -o LogLevel=ERROR
        -o ConnectTimeout=10
      )

      # 1) wait until SSH responds
      deadline=$(( $(date +%s) + $(echo "$WAIT_TIMEOUT" | sed -E 's/m$/*60/;s/s$//' | bc) ))
      while ! ssh "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP" 'true' 2>/dev/null; do
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "timed out waiting for SSH on $INSTANCE_IP" >&2
          exit 1
        fi
        sleep 5
      done

      # 2) wait for runed gRPC port via remote /dev/tcp
      while ! ssh "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP" "</dev/tcp/127.0.0.1/$GRPC_PORT" 2>/dev/null; do
        if [ "$(date +%s)" -ge "$deadline" ]; then
          echo "timed out waiting for runed gRPC on :$GRPC_PORT" >&2
          exit 1
        fi
        sleep 5
      done

      # The CLI on the instance connects to grpc_port. Nothing in this file is secret.
      ssh "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP" 'cat > /tmp/rune-cli.yaml' <<< \
        "{current-context: local, contexts: {local: {server: 'localhost:$GRPC_PORT'}}}"

      # 3) bootstrap. runed creates the first token only once.
      if ! ssh "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP" \
        'sudo rune admin bootstrap --out-file /tmp/rune-admin.token --config /tmp/rune-cli.yaml && sudo chmod 644 /tmp/rune-admin.token'; then
        echo "The bootstrap failed. If the cluster is already bootstrapped, the token exists: look for it" >&2
        echo "at $TOKEN_LOCAL_PATH here, or at /tmp/rune-admin.token on the instance, readable with sudo." >&2
        echo "Keep it, and stop Terraform from trying again (rune is the name of your module block):" >&2
        echo "  terraform untaint 'module.rune.null_resource.bootstrap[0]'" >&2
        exit 1
      fi

      # 4) copy token down + lock it down
      mkdir -p "$(dirname "$TOKEN_LOCAL_PATH")"
      scp "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP:/tmp/rune-admin.token" "$TOKEN_LOCAL_PATH"
      chmod 600 "$TOKEN_LOCAL_PATH"

      # 5) wipe the remote copy
      ssh "$${ssh_opts[@]}" "$SSH_USER@$INSTANCE_IP" 'sudo shred -u /tmp/rune-admin.token || sudo rm -f /tmp/rune-admin.token'

      echo "bootstrap complete: $TOKEN_LOCAL_PATH"
    BOOTSTRAP
  }

  depends_on = [aws_instance.this, aws_eip.this]
}
