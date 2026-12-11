# Preflight check: verify local ssh-agent has the private VM key loaded before terraform apply.
# Note: check_ssh_agent.py always exits 0 so `terraform destroy` is never blocked.
data "external" "ssh_agent_check" {
  program = ["python3", "${path.module}/files/check_ssh_agent.py"]

  query = {
    public_key_path = var.private_vm_public_key_path
  }
}

resource "terraform_data" "ssh_agent_preflight" {
  triggers_replace = [
    var.private_vm_public_key_path,
  ]

  lifecycle {
    precondition {
      condition     = !var.enable_ssh_agent_check || data.external.ssh_agent_check.result.loaded == "true"
      error_message = <<-EOT
        [SSH Agent Preflight Check Failed]
        Reason: ${data.external.ssh_agent_check.result.message}

        Bastion does not store any SSH private keys. Before running `terraform apply` (and for `ssh -A` / `tiup cluster --ssh=system` to reach private TiDB VMs), please start ssh-agent and add your passphrase-protected private key:
          eval "$(ssh-agent -s)"
          ssh-add ${trimsuffix(var.private_vm_public_key_path, ".pub")}
          ssh-add -L

        To bypass this check intentionally, run:
          terraform apply -var="enable_ssh_agent_check=false"
      EOT
    }
  }
}
