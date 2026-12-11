# Terraform AWS TiDB Deployment (Private 3-AZ + SSM + Local `ssh-agent`)

Terraform configuration to provision a hardened, 3-AZ colocated TiDB / `tidb-one` test environment on AWS (Amazon Linux 2023 ARM64, Graviton4 `m8g`) with **zero public ingress (`0.0.0.0/0`)**, **no public IPs on EC2 instances**, and **no static SSH private keys stored on the Bastion host**.

---

## Architecture

```mermaid
flowchart LR
    PC["Local PC<br/>(RSA-4096 + Passphrase in ssh-agent)<br/>AWS CLI + session-manager-plugin"]

    subgraph AWS["AWS VPC (172.20.0.0/16) — Zero 0.0.0.0/0 Inbound"]
        NAT["Single Shared NAT Gateway<br/>(Outbound only)"]

        subgraph Priv0["Private Subnet AZ-a (172.20.1.0/24)"]
            Bastion["Bastion (m8g.xlarge)<br/>No Public IP / No SG Ingress<br/>SSM Enabled / Zero SSH Keys<br/>TiUP + sysbench + Prometheus + Grafana"]
        end

        NLB["Internal NLB<br/>:4000 -> TiProxy :6000<br/>:3000 -> Grafana :3000<br/>:2379 -> Dashboard :2379"]

        subgraph PrivNodes["3-AZ Private Subnets (AZ-a / AZ-b / AZ-c)"]
            N0["tidb-node-0 (m8g.4xlarge)<br/>TiProxy + TiDB + TiKV + PD<br/>No SSM / User Pubkey SSH Only"]
            N1["tidb-node-1 (m8g.4xlarge)<br/>TiProxy + TiDB + TiKV + PD<br/>No SSM / User Pubkey SSH Only"]
            N2["tidb-node-2 (m8g.4xlarge)<br/>TiProxy + TiDB + TiKV + PD<br/>No SSM / User Pubkey SSH Only"]
        end
    end

    PC -- "AWS SSM Session<br/>(SSH-over-SSM + 60s EIC + -A -D 1080)<br/>or SSM Port Forwarding" --> Bastion
    Bastion -- "SSH via Forwarded ssh-agent<br/>(No private keys on Bastion)" --> PrivNodes
    Bastion -- "SQL / Metrics" --> NLB
    NLB --> PrivNodes
    Bastion -. "Outbound" .-> NAT
    PrivNodes -. "Outbound" .-> NAT
```

### Key Design & Security Highlights

| Component | Configuration |
|---|---|
| **Network** | 3-AZ VPC (`172.20.0.0/16`), 1 shared NAT Gateway for outbound traffic (`single_nat_gateway = true`), **zero `0.0.0.0/0` inbound rules**, no API Gateways. |
| **Bastion (`m8g.xlarge`)** | Deployed in `private_subnets[0]` with **no public IP**, **no inbound SG rules (port 22 closed)**, **no EC2 KeyPair**, and **zero SSH keys on disk**. Accessed exclusively via AWS SSM (`AmazonSSMManagedInstanceCore`). Hosts `tiup`, `mariadb`, `sysbench`, Prometheus, and Grafana. |
| **3 TiDB Nodes (`m8g.4xlarge` x 3)** | Deployed across 3 AZs (`2a/2b/2c`) with 500 GiB `gp3` `/data` disks (8000 IOPS / 500 MB/s). **No SSM** (`iam_instance_profile` omitted). SSH accepts **only** your local public key (`var.private_vm_public_key_path`). |
| **Owner-Scoped SSM Role** | `ssm.tf` provisions `<prefix>-<region>-ssm-login-role`, restricting `sts:AssumeRole` by `aws:userid` (`*:<owner_email>`) and restricting `ssm:StartSession` / `ec2-instance-connect:SendSSHPublicKey` to EC2 instances tagged `Owner = <owner_email>`. |
| **Preflight `ssh-agent` Check** | `preflight.tf` verifies your local `ssh-agent` has the private key matching `var.private_vm_public_key_path` loaded before `terraform apply` (never blocks `terraform destroy`). |
| **VM Init Hygiene** | `user_data` automatically removes unused `python3-lxml`, `/root/.ssh/authorized_keys`, and cloud-init cached `/var/lib/cloud/instances/*/user-data*`. |

---

## Prerequisites

1. **Terraform** `>= 1.5`
2. **AWS CLI v2** and **Session Manager Plugin**:
   ```bash
   # macOS (Homebrew)
   brew install awscli
   brew install --cask session-manager-plugin
   ```
3. **Python 3** (used by `files/check_ssh_agent.py` during Terraform preflight).
4. **Local passphrase-protected RSA-4096 SSH key** for the 3 private TiDB VMs:
   ```bash
   ssh-keygen -t rsa -b 4096 -f ~/.ssh/id_rsa_private_vm
   ```

---

## Quick Start

### 1. Configure Variables & Credentials

Copy the example tfvars file and fill in your personal values (`terraform.tfvars` and `.env` are gitignored):

```bash
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`:
```hcl
owner_email                = "you@example.com"
private_vm_public_key_path = "/Users/you/.ssh/id_rsa_private_vm.pub"
```

Export your AWS credentials (or place them in `.env` and `set -a && source .env && set +a`).

### 2. Load Private Key into Local `ssh-agent`

Because Bastion stores **no SSH private keys**, your local `ssh-agent` must be loaded before `terraform apply` (and whenever connecting via `./connect.sh`):

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_rsa_private_vm
ssh-add -L
```

### 3. Provision Infrastructure

```bash
terraform init
terraform plan
terraform apply
```

> To intentionally bypass the local `ssh-agent` preflight check (e.g., when updating tags/IAM only), pass:
> ```bash
> terraform apply -var="enable_ssh_agent_check=false"
> ```

After `terraform apply` succeeds, Terraform generates `tiup-topology.yaml` and three executable helper scripts (`0755`, auto-sourcing `.env` if present):
- `connect.sh`
- `connect-grafana.sh`
- `connect-tidash.sh`

---

## Connecting to Bastion, Grafana, and TiDB Dashboard

### 1. Connect to Bastion (`./connect.sh`)

```bash
# Default: SSH-over-SSM with Agent Forwarding (-A) + SOCKS5 dynamic proxy (-D 1080)
# Pushes a 60s ephemeral pubkey via EC2 Instance Connect (never written to disk)
./connect.sh

# Assume the Owner-scoped SSM login role first
./connect.sh --role

# Custom local SOCKS5 port
./connect.sh --socks-port 10808

# Pure AWS SSM interactive shell as ec2-user (no ssh-agent forwarding)
./connect.sh --ssm
```

Once connected with the default `./connect.sh`:
- Run `ssh-add -l` on Bastion to confirm your forwarded key is available.
- SSH into any private TiDB node directly: `ssh ec2-user@<tidb-node-private-ip>`.
- Point your browser to SOCKS5 proxy `127.0.0.1:1080` to reach VPC-internal endpoints (Grafana, Prometheus, TiDB Dashboard) directly.

### 2. Access Grafana (`./connect-grafana.sh`)

```bash
# Starts SSM port forwarding -> http://127.0.0.1:13000 (default login: admin / admin)
./connect-grafana.sh

# Optional: custom local port or Owner-scoped role
./connect-grafana.sh --role -p 13001
```

### 3. Access TiDB Dashboard (`./connect-tidash.sh`)

```bash
# Starts SSM remote port forwarding to Internal NLB:2379 -> http://127.0.0.1:12379/dashboard/
./connect-tidash.sh

# Optional: custom local port or Owner-scoped role
./connect-tidash.sh --role -p 12380
```

---

## Deploying TiDB Cluster via TiUP (Zero Keys on Bastion)

With your local `ssh-agent` forwarded into Bastion via `./connect.sh`, pass `--ssh=system` to `tiup cluster` so TiUP uses the forwarded `ssh-agent` without requiring any private key file on Bastion:

```bash
# On Bastion (connected via ./connect.sh)
tiup --version
tiup cluster check tiup-topology.yaml --ssh=system
tiup cluster check tiup-topology.yaml --apply --ssh=system
tiup cluster deploy <cluster-name> <tidb-version> tiup-topology.yaml --user ec2-user --ssh=system
tiup cluster start <cluster-name> --ssh=system

# Connect to TiDB via Internal NLB (NLB:4000 -> TiProxy:6000)
mysql -h <nlb-endpoint> -P 4000 -u root -e "SELECT VERSION();"
```

---

## Cleanup

```bash
terraform destroy
```
