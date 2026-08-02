# Contract: Environment Variables Schema (.env)

**Feature**: `001-datahub-gcp-deploy`

This document defines the complete schema for the `.env` file placed at
`/opt/datahub/.env` on the VM. This file is the runtime secrets bundle (FR-008).

`.env` MUST be in `.gitignore`. `.env.example` with placeholder values MUST be
committed to the repository.

---

## Required Variables

| Variable | Example Value | Sensitive | Description |
|----------|--------------|-----------|-------------|
| `DATAHUB_VERSION` | `v0.13.3` | No | DataHub image tag. Must match a published release tag. Never use `latest`. |
| `CLOUDFLARE_TUNNEL_TOKEN` | `eyJhI...` | **Yes** | Cloudflare Tunnel token from Zero Trust dashboard → Tunnels → your tunnel → token. |
| `MYSQL_ROOT_PASSWORD` | `<random-32-chars>` | **Yes** | MySQL root password. Generate with `openssl rand -hex 32`. |
| `MYSQL_PASSWORD` | `<random-32-chars>` | **Yes** | MySQL password for the DataHub GMS user. Generate with `openssl rand -hex 32`. |
| `DATAHUB_GMS_SECRET` | `<random-32-chars>` | **Yes** | Internal GMS secret key used for token signing. Generate with `openssl rand -hex 32`. |
| `DATAHUB_SECRET` | `<random-32-chars>` | **Yes** | Frontend session secret. Generate with `openssl rand -hex 32`. |

---

## Optional Variables (with defaults in docker-compose.yml)

| Variable | Default | Description |
|----------|---------|-------------|
| `ELASTICSEARCH_PORT` | `9200` | Elasticsearch HTTP port (internal only) |
| `KAFKA_BROKER_PORT` | `9092` | Kafka broker port (internal only) |
| `GMS_PORT` | `8080` | DataHub GMS port (internal only) |
| `DATAHUB_MAPPED_GMS_PORT` | — | Set to expose GMS externally (not recommended in lab) |

---

## Generating Secret Values

```bash
# Generate a 32-byte hex secret (safe for all secret fields):
openssl rand -hex 32

# Or using Python:
python3 -c "import secrets; print(secrets.token_hex(32))"
```

---

## .env.example File (committed to repository)

```dotenv
# DataHub version — update to upgrade the stack (see operator-commands.md)
DATAHUB_VERSION=v0.13.3

# Cloudflare Tunnel token — copy from Zero Trust dashboard
CLOUDFLARE_TUNNEL_TOKEN=REPLACE_WITH_YOUR_TUNNEL_TOKEN

# MySQL credentials — generate with: openssl rand -hex 32
MYSQL_ROOT_PASSWORD=REPLACE_WITH_RANDOM_SECRET
MYSQL_PASSWORD=REPLACE_WITH_RANDOM_SECRET

# DataHub internal secrets — generate with: openssl rand -hex 32
DATAHUB_GMS_SECRET=REPLACE_WITH_RANDOM_SECRET
DATAHUB_SECRET=REPLACE_WITH_RANDOM_SECRET
```

---

## Validation Check

Before starting the stack, verify the `.env` file is complete:

```bash
required_vars="DATAHUB_VERSION CLOUDFLARE_TUNNEL_TOKEN MYSQL_ROOT_PASSWORD \
  MYSQL_PASSWORD DATAHUB_GMS_SECRET DATAHUB_SECRET"

for var in $required_vars; do
  val=$(grep "^${var}=" /opt/datahub/.env | cut -d= -f2)
  if [ -z "$val" ] || echo "$val" | grep -q "REPLACE_WITH"; then
    echo "MISSING or placeholder: $var"
  fi
done
echo "Validation complete"
```
