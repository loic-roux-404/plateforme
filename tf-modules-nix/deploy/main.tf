data "external" "deploy_key" {
  program = ["bash", "${path.module}/key-to-age.sh"]

  query = {
    key  = pathexpand(var.ssh_connection.private_key)
    args = "-private-key"
  }
}

resource "terraform_data" "check_ssh" {
  connection {
    type        = "ssh"
    user        = var.ssh_connection.user
    private_key = file(pathexpand(var.ssh_connection.private_key))
    host        = var.node_address
    timeout     = "1m"
  }

  provisioner "remote-exec" {
    inline = ["echo 'SSH connection ready'", ]
  }
}

data "external" "machine_key_pub" {
  depends_on = [terraform_data.check_ssh]
  program    = ["bash", "${path.module}/retrieve-vm-age-key.sh"]

  query = {
    machine_ip = var.node_address
  }
}

resource "tls_private_key" "machine_key" {
  algorithm = "ED25519"
}

resource "terraform_data" "node_id_tracker" {
  input = var.node_id
}

resource "terraform_data" "node_address_tracker" {
  input = var.node_address
}

resource "terraform_data" "nix_flake_tracker" {
  input = var.nix_flake
}

resource "local_sensitive_file" "secured_machine_key" {
  content  = tls_private_key.machine_key.public_key_openssh
  filename = "${path.cwd}/${var.node_id}.pub"

  lifecycle {
    replace_triggered_by = [terraform_data.node_id_tracker]
  }
}

data "external" "secured_machine_key_pub" {
  depends_on = [terraform_data.check_ssh]
  program    = ["bash", "${path.module}/key-to-age.sh"]

  query = {
    key = pathexpand(local_sensitive_file.secured_machine_key.filename)
  }
}

resource "local_sensitive_file" "non_encrypted_secrets" {
  content = yamlencode(merge(var.nixos_transient_secrets, {
    nodePrivateKey = tls_private_key.machine_key.private_key_openssh
  }))
  filename = "${path.cwd}/${var.node_id}.yaml"

  lifecycle {
    replace_triggered_by = [terraform_data.node_id_tracker, terraform_data.node_address_tracker, terraform_data.nix_flake_tracker]
  }
}

locals {
  all_recipients = [
    data.external.machine_key_pub.result.key,
    data.external.secured_machine_key_pub.result.key
  ]
}

resource "terraform_data" "create_transient_secrets" {
  triggers_replace = {
    changed_secrets   = local_sensitive_file.non_encrypted_secrets
    changed_node      = var.node_id
    changed_nix_flake = var.nix_flake
  }
  provisioner "local-exec" {
    environment = {
      SOPS_AGE_KEY = data.external.deploy_key.result.key
      SOPS_AGE_RECIPIENTS = join(",", [
        for each in local.all_recipients : each if each != ""
      ])
    }
    interpreter = ["sops", "--encrypt", "--in-place"]
    command     = local_sensitive_file.non_encrypted_secrets.filename
  }
}

data "local_sensitive_file" "encrypted_secrets" {
  depends_on = [terraform_data.create_transient_secrets]
  filename   = local_sensitive_file.non_encrypted_secrets.filename
}

resource "terraform_data" "upload_secrets" {
  triggers_replace = {
    changed_secrets   = data.local_sensitive_file.encrypted_secrets.content
    changed_node      = var.node_id
    changed_nix_flake = var.nix_flake
  }
  connection {
    type        = "ssh"
    user        = var.ssh_connection.user
    private_key = file(pathexpand(var.ssh_connection.private_key))
    host        = var.node_address
  }

  provisioner "file" {
    content     = data.local_sensitive_file.encrypted_secrets.content
    destination = "/home/${var.ssh_connection.user}/secrets.yaml"
  }
}

locals {
  components     = split("#", var.nix_flake)
  uri            = local.components[0]
  attribute_path = local.components[1]
  real_flake     = "${local.uri}#nixosConfigurations.${local.attribute_path}"
  nix_rebuild_interpreter = concat(
    [
      "nixos-rebuild",
      "--no-reexec",
      "--build-host", "${var.ssh_connection.user}@${var.node_address}",
      "--target-host", "${var.ssh_connection.user}@${var.node_address}"
    ],
    var.nix_rebuild_arguments
  )
}

data "external" "instantiate" {
  depends_on = [terraform_data.upload_secrets]
  program    = ["bash", "${path.module}/instantiate.sh", local.real_flake]
}

resource "terraform_data" "deploy" {
  triggers_replace = {
    derivation = data.external.instantiate.result["path"]

    # Secrets live at a runtime path (sops.defaultSopsFile, validateSopsFiles=false),
    # so a value-only rotation does not change the derivation. Without this trigger
    # the new value never reaches the node until an unrelated switch or a reboot.
    changed_secrets = data.local_sensitive_file.encrypted_secrets.content
  }

  # switch first; on failure (typically switchInhibitors, e.g. a dbus
  # implementation change refuses live switch) fall back to boot + reboot and
  # re-run switch on the booted system so terraform records a clean success.
  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    environment = {
      NIX_SSHOPTS = var.nix_ssh_options
      # Empty = drop nixos-rebuild's built-in SSH ControlMaster. Its socket is
      # $TMPDIR/nixos-rebuild.XXXXXXXX/ssh-<64-hex>.<16> — >104 chars under the
      # devShell TMPDIR, so macOS rejects it ("unix_listener: path too long").
      # Costs extra connections, buys portability.
      NIXOS_REBUILD_SSH_DEFAULT_OPTS = ""
      REBUILD                        = join(" ", concat(local.nix_rebuild_interpreter, ["--flake", var.nix_flake]))
      TARGET                         = "${var.ssh_connection.user}@${var.node_address}"
    }
    command = <<-EOT
      set -euo pipefail
      if $REBUILD switch; then
        exit 0
      fi
      echo "paas-deploy: switch failed (switchInhibitors?) — retrying via boot + reboot" >&2
      $REBUILD boot
      ssh $NIX_SSHOPTS "$TARGET" 'sudo reboot' || true
      # wait for the node to go down (bounded: if reboot never happened, the
      # final switch below re-surfaces the real error)
      down_deadline=$((SECONDS + 180))
      while ssh -o ConnectTimeout=5 $NIX_SSHOPTS "$TARGET" true 2>/dev/null; do
        [[ $SECONDS -lt $down_deadline ]] || break
        sleep 10
      done
      # wait for it to come back
      up_deadline=$((SECONDS + 600))
      until ssh -o ConnectTimeout=5 $NIX_SSHOPTS "$TARGET" true 2>/dev/null; do
        [[ $SECONDS -lt $up_deadline ]] || { echo "node did not come back after reboot" >&2; exit 1; }
        sleep 10
      done
      $REBUILD switch
    EOT
  }
}

resource "terraform_data" "reset" {
  count = var.nix_flake_reset != null ? 1 : 0
  input = {
    nix_flake_reset         = var.nix_flake_reset
    nix_rebuild_interpreter = local.nix_rebuild_interpreter
    nix_ssh_options         = var.nix_ssh_options
  }

  provisioner "local-exec" {
    when       = destroy
    on_failure = continue
    interpreter = concat(
      self.input.nix_rebuild_interpreter,
      ["--flake", self.input.nix_flake_reset]
    )
    environment = {
      NIX_SSHOPTS                    = self.input.nix_ssh_options
      NIXOS_REBUILD_SSH_DEFAULT_OPTS = ""
    }
    command = "switch"
  }

  lifecycle {
    create_before_destroy = true
  }
}

output "config" {
  depends_on = [terraform_data.deploy]
  value = merge(var.config, {
    node_address = var.node_address
    node_id      = var.node_id
  })
}

# Node's Terraform bearer session for the T3 orchestration API: issued by the
# t3TerraformSession activation script, read back over the deploy SSH. Empty
# on nodes without a T3 worker. Consumed by tf-modules-nix/t3-environments
# (tokens) through the network layer output.
data "external" "t3_token" {
  depends_on = [terraform_data.deploy]
  program = ["bash", "${path.module}/retrieve-t3-token.sh"]
  query = {
    user          = var.ssh_connection.user
    host          = var.node_address
    ssh_options   = var.nix_ssh_options
    identity_file = pathexpand(var.ssh_connection.private_key)
    token_path    = "/home/${var.ssh_connection.user}/.config/t3-terraform-token"
  }
}

output "t3_terraform_token" {
  value     = data.external.t3_token.result.token
  sensitive = true
}
