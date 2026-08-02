#!/usr/bin/env bash
# Validates that all required .env variables are set and non-placeholder.
# Usage: bash validate-env.sh [/path/to/.env]
# Exits 0 if valid; exits 1 and prints per-variable errors if not.
set -euo pipefail

ENV_FILE="${1:-/opt/datahub/.env}"

if [[ ! -f "$ENV_FILE" ]]; then
  echo "ERROR: $ENV_FILE not found."
  exit 1
fi

required_vars=(
  DATAHUB_VERSION
  CLOUDFLARE_TUNNEL_TOKEN
  MYSQL_ROOT_PASSWORD
  MYSQL_PASSWORD
  DATAHUB_GMS_SECRET
  DATAHUB_SECRET
)

errors=0
for var in "${required_vars[@]}"; do
  val="$(grep "^${var}=" "$ENV_FILE" 2>/dev/null | cut -d= -f2- || true)"
  if [[ -z "$val" ]]; then
    echo "MISSING: $var is not set in $ENV_FILE"
    errors=$((errors + 1))
  elif echo "$val" | grep -q "REPLACE_WITH"; then
    echo "PLACEHOLDER: $var still has placeholder value — replace with a real value"
    errors=$((errors + 1))
  fi
done

if [[ $errors -gt 0 ]]; then
  echo ""
  echo "Found $errors problem(s) in $ENV_FILE. Fix them before starting the stack."
  exit 1
fi

echo "OK: All required variables are set in $ENV_FILE"
