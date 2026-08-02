# Runbook: Cloudflare Tunnel Failure

**Symptom**: `https://<datahub-subdomain>.<domain>` returns a Cloudflare error page
(1033, 1016, or generic 502/503). DataHub containers are running locally but the
public URL is unreachable.

---

## Diagnosis

### Step 1 — Check tunnel container status

```bash
ZONE=asia-southeast1-a
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker compose -f /opt/datahub/docker-compose.yml ps cloudflared"
```

Expected: `cloudflared   Up`

### Step 2 — Check tunnel logs

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker compose -f /opt/datahub/docker-compose.yml logs --tail=50 cloudflared"
```

**Healthy log lines** (connection established):
```
Registered tunnel connection connIndex=0
```

**Problem log lines**:
- `failed to connect to the Cloudflare edge` → network/token issue
- `Authentication error` → invalid token
- `context deadline exceeded` → transient network issue; retry

---

## Recovery

### Case A: Container exited or restarting

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="cd /opt/datahub && docker compose restart cloudflared"
```

Wait 30 seconds, then check the public URL. Docker `restart: always` handles most
transient disconnects automatically — this step handles the case where the container
exited before Docker could restart it.

### Case B: Invalid or expired tunnel token

1. Go to Cloudflare Zero Trust → Networks → Tunnels → your tunnel
2. Click the three-dot menu → "Configure" → copy the new token
3. Update the token on the VM:

```bash
ZONE=asia-southeast1-a
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE"
# Inside VM:
nano /opt/datahub/.env
# Change CLOUDFLARE_TUNNEL_TOKEN to the new value, save, exit
cd /opt/datahub && docker compose up -d cloudflared
```

### Case C: DataHub frontend is the actual problem

The tunnel is healthy but the service it proxies is down. Check:

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker compose -f /opt/datahub/docker-compose.yml logs --tail=30 datahub-frontend"
```

If datahub-frontend is crashing, resolve that service first — the tunnel itself is fine.

---

## Escalation

If tunnel recovery fails after the above steps:

1. Delete the tunnel in Cloudflare dashboard (Zero Trust → Networks → Tunnels)
2. Create a new tunnel
3. Update the public hostname to point to `http://datahub-frontend:9002`
4. Copy the new tunnel token to `/opt/datahub/.env`
5. `docker compose restart cloudflared`

**DataHub availability during tunnel outage**: DataHub continues running locally.
The `docker compose` stack is unaffected. Only external access via the Cloudflare
URL is impacted.
