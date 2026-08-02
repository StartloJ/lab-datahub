# Runbook: Disk Space Pressure

**Symptom**: `df -h /` shows ≥85% usage. Containers may begin failing with I/O
errors. Elasticsearch or Kafka may log write errors.

---

## Diagnosis

### Step 1 — Check overall disk usage

```bash
ZONE=asia-southeast1-a
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="df -h /"
```

### Step 2 — Identify top consumers

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="sudo du -sh /var/lib/docker/volumes/* 2>/dev/null | sort -hr | head -10"
```

Expected largest volumes (in approximate order):
- `elasticsearch-data` — Elasticsearch indices
- `kafka-data` — Kafka log segments
- `mysql-data` — MySQL database
- Docker image cache — pulled images

### Step 3 — Check Docker image cache

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker system df"
```

---

## Recovery

### Free space: remove unused Docker images

Safe to run any time — only removes images not referenced by a running container:

```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="docker image prune -f"
```

### Free space: truncate Kafka log segments

Kafka retains logs for 7 days (`KAFKA_LOG_RETENTION_HOURS=168`) by default.
To reduce immediately, add a size limit to the compose environment:

```yaml
# In docker-compose.yml, under broker → environment:
KAFKA_LOG_RETENTION_BYTES: "2147483648"   # 2 GB per partition
```

Then restart the broker:
```bash
docker compose up -d broker
```

### Free space: Elasticsearch index management

List indices by size:
```bash
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="curl -s 'http://localhost:9200/_cat/indices?v&s=store.size:desc' | head -20"
```

Elasticsearch indices for DataHub are managed by DataHub GMS. Avoid manually
deleting indices — use the DataHub UI or GMS API to remove metadata entities instead.

### Resize disk (non-destructive, recommended for long-term use)

```bash
# From local machine — edit terraform.tfvars first:
cd deploy/tofu
# Change disk_size_gb = 200
tofu apply
```

After apply, extend the filesystem on the VM:
```bash
ZONE=asia-southeast1-a
gcloud compute ssh datahub-lab --tunnel-through-iap --zone="$ZONE" \
  --command="sudo resize2fs /dev/sda1 && df -h /"
```

---

## Disk Sizing Recommendations

| Component | Approximate Size | Notes |
|-----------|-----------------|-------|
| Docker images (all services) | ~15–20 GB | Fixed; decreases after `docker image prune` |
| Elasticsearch indices | 5–50 GB | Grows with metadata volume |
| Kafka log segments | 2–20 GB | Bounded by retention policy |
| MySQL data | 1–10 GB | Grows slowly; metadata catalog entries |
| OS + Docker overhead | ~5 GB | Fixed |
| **Total (recommended default)** | **100 GB SSD** | Safe for most lab workloads |
| **Recommended for production** | **200+ GB SSD** | Allows growth headroom |

**Warning threshold**: Monitor disk usage; take action at ≥80% to avoid service
disruption. Elasticsearch will stop indexing when disk reaches 85% by default
(`cluster.routing.allocation.disk.watermark.low`).
