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
LOCAL_PORT="13000"
USE_ROLE="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --role)
      USE_ROLE="true"
      shift
      ;;
    -p|--port)
      LOCAL_PORT="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $(basename "$0") [--role] [-p|--port LOCAL_PORT (default: 13000)]"
      exit 0
      ;;
    *)
      LOCAL_PORT="$1"
      shift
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
    --role-session-name dzg-ssm-grafana \
    --query 'Credentials.[`export AWS_ACCESS_KEY_ID=`+AccessKeyId, `export AWS_SECRET_ACCESS_KEY=`+SecretAccessKey, `export AWS_SESSION_TOKEN=`+SessionToken]' \
    --output text)"
fi

echo "Starting SSM Port Forwarding to Grafana via Bastion ($BASTION_INSTANCE_ID)..."
echo "Open in browser: http://127.0.0.1:$LOCAL_PORT  (default: admin / admin)"
exec aws ssm start-session \
  --region "$AWS_REGION" \
  --target "$BASTION_INSTANCE_ID" \
  --document-name AWS-StartPortForwardingSession \
  --parameters "{\"portNumber\":[\"3000\"],\"localPortNumber\":[\"$LOCAL_PORT\"]}"
