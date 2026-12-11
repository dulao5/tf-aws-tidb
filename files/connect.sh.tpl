#!/usr/bin/env bash
set -euo pipefail

# Prefer Homebrew ARM64 binaries (e.g. /opt/homebrew/bin/aws) over stale /usr/local/bin x86_64 binaries on Apple Silicon
if [[ -d /opt/homebrew/bin ]]; then
  export PATH="/opt/homebrew/bin:$PATH"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
AWS_REGION="${aws_region}"
BASTION_INSTANCE_ID="${bastion_instance_id}"
SSM_LOGIN_ROLE_ARN="${ssm_login_role_arn}"
PRIVATE_VM_PUB_KEY="${private_vm_public_key_path}"
PRIVATE_VM_PRIV_KEY="$${PRIVATE_VM_PUB_KEY%.pub}"
NLB_ENDPOINT="${nlb_internal_tidb}"
SOCKS_PORT="1080"

MODE="ssh"
USE_ROLE="false"

usage() {
  cat <<EOF
Usage: $(basename "$0") [--ssm] [--role] [--socks-port PORT]

  (default), --ssh   SSH-over-SSM with Agent Forwarding (-A) + SOCKS5 dynamic proxy (-D $SOCKS_PORT)
                     (uses 60s ephemeral EC2 Instance Connect pubkey; forwards local ssh-agent to private TiDB VMs)
  --ssm, ssm         Pure AWS SSM interactive login to Bastion ($BASTION_INSTANCE_ID) as ec2-user (no ssh-agent forwarding)
  --role             Assume Owner-scoped SSM login role ($SSM_LOGIN_ROLE_ARN) first
  --socks-port PORT  SOCKS5 local port for default SSH mode (default: 1080)

Internal NLB (from Bastion): mysql -h $NLB_ENDPOINT -P 4000 -u root
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ssh|ssh)
      MODE="ssh"
      shift
      ;;
    --ssm|ssm)
      MODE="ssm"
      shift
      ;;
    --role)
      USE_ROLE="true"
      shift
      ;;
    --socks-port)
      SOCKS_PORT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$${AWS_ACCESS_KEY_ID:-}" && -f "$SCRIPT_DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$SCRIPT_DIR/.env"
  set +a
fi

if [[ "$USE_ROLE" == "true" ]]; then
  echo "Assuming SSM login role: $SSM_LOGIN_ROLE_ARN"
  eval "$(aws sts assume-role \
    --role-arn "$SSM_LOGIN_ROLE_ARN" \
    --role-session-name dzg-ssm \
    --query 'Credentials.[`export AWS_ACCESS_KEY_ID=`+AccessKeyId, `export AWS_SECRET_ACCESS_KEY=`+SecretAccessKey, `export AWS_SESSION_TOKEN=`+SessionToken]' \
    --output text)"
fi

if [[ "$MODE" == "ssh" ]]; then
  PUB_CORE="$(awk '{print $1" "$2}' "$PRIVATE_VM_PUB_KEY")"
  if ! ssh-add -L 2>/dev/null | grep -Fq "$PUB_CORE"; then
    echo "ERROR: Local ssh-agent does not have $PRIVATE_VM_PRIV_KEY loaded." >&2
    echo "Please run:" >&2
    echo "  eval \"\$(ssh-agent -s)\"" >&2
    echo "  ssh-add $PRIVATE_VM_PRIV_KEY" >&2
    exit 1
  fi

  echo "Pushing 60s ephemeral SSH public key to Bastion ($BASTION_INSTANCE_ID) via EC2 Instance Connect..."
  aws ec2-instance-connect send-ssh-public-key \
    --region "$AWS_REGION" \
    --instance-id "$BASTION_INSTANCE_ID" \
    --instance-os-user ec2-user \
    --ssh-public-key "file://$PRIVATE_VM_PUB_KEY" >/dev/null

  echo "Connecting to Bastion ($BASTION_INSTANCE_ID) via SSH-over-SSM with Agent Forwarding (-A) & SOCKS5 (-D $SOCKS_PORT)..."
  exec ssh -A -D "$SOCKS_PORT" -i "$PRIVATE_VM_PRIV_KEY" \
    -o StrictHostKeyChecking=no \
    -o ProxyCommand="aws ssm start-session --region $AWS_REGION --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p" \
    "ec2-user@$BASTION_INSTANCE_ID"
else
  echo "Connecting to Bastion ($BASTION_INSTANCE_ID) via AWS SSM (ec2-user)..."
  exec aws ssm start-session \
    --region "$AWS_REGION" \
    --target "$BASTION_INSTANCE_ID" \
    --document-name AWS-StartInteractiveCommand \
    --parameters 'command=sudo su - ec2-user'
fi
