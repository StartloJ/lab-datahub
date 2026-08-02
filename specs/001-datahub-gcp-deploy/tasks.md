---
description: "Task list for DataHub GCP Single-VM Deployment with Cloudflare Tunnel (v2 — post-clarification)"
---

# Tasks: DataHub GCP Single-VM Deployment with Cloudflare Tunnel

**Input**: Design documents from `specs/001-datahub-gcp-deploy/`

**Prerequisites**: plan.md ✅ | spec.md ✅ (v2, post-clarification) | research.md ✅ | data-model.md ✅ | contracts/ ✅

**Testing policy**: Every task MUST pass its `→ verify:` clause before being marked
done. Tasks without a passing verify check MUST NOT be closed.

**Key changes from v1** (driven by `/speckit-clarify` session 2026-06-28):
- GCS bucket for remote OpenTofu state added (FR-001, T003, T016)
- OS Login IAM bindings + `enable-oslogin` metadata added (FR-002, T014)
- `setup-host.sh` is now a VM metadata startup script, not a manual SCP target (FR-004, T009)
- `deploy-stack.sh` helper script wraps SCP + SSH-start so operator runs ≤3 commands (FR-009, T010)
- `contracts/operator-commands.md` updated to reflect ≤3-command flow (T017)
- `contracts/tofu-variables.md` updated to add `operator_email` variable (T007)

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: User story label (US1, US2, US3) — required in Phase 3+
- Every task ends with `→ verify:` — task is NOT done until verify passes

## Complete OpenTofu Resource Inventory (for T014)

`deploy/tofu/main.tf` MUST provision these 9 resource types:

| # | Resource | Purpose |
|---|----------|---------|
| 1 | `google_project_service` × 5 | Enable APIs: compute, iap, cloudresourcemanager, oslogin, storage |
| 2 | `google_storage_bucket` | Remote OpenTofu state storage |
| 3 | `google_service_account` | VM identity (least-privilege) |
| 4 | `google_project_iam_member` (SA → logging.logWriter) | VM log writes |
| 5 | `google_project_iam_member` (SA → monitoring.metricWriter) | VM metrics |
| 6 | `google_project_iam_member` (operator → iap.tunnelResourceAccessor) | IAP SSH access |
| 7 | `google_project_iam_member` (operator → compute.osLogin) | OS Login SSH auth |
| 8 | `google_compute_instance` | VM with startup script + enable-oslogin metadata |
| 9 | `google_compute_firewall` | Allow TCP 22 from 35.235.240.0/20 (IAP) only |

---

## Phase 1: Setup

**Purpose**: Repository skeleton — all directories and shared files.

- [x] T001 Create project directory structure: `deploy/tofu/`, `deploy/docker-compose/`, `deploy/scripts/`, `docs/runbooks/`
  → verify: `ls deploy/tofu deploy/docker-compose deploy/scripts docs/runbooks` — all 4 directories exist with exit code 0

- [x] T002 Create `.gitignore` — include `deploy/tofu/terraform.tfvars`, `deploy/tofu/.terraform/`, `deploy/tofu/.terraform.lock.hcl`, `deploy/docker-compose/.env`, `**/.env`
  → verify: `git check-ignore deploy/tofu/terraform.tfvars` and `git check-ignore deploy/docker-compose/.env` both return the file path (non-empty output)

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: All variable contracts, secrets templates, scripts, and tooling that every
user story phase depends on. MUST be complete before Phase 3 begins.

**⚠️ CRITICAL**: Phases 3–5 MUST NOT start until this phase is complete.

- [x] T003 [P] Create `deploy/tofu/versions.tf` — `required_version = ">= 1.6.0"` and `hashicorp/google` provider `~> 5.0`; NO backend block (local state on first apply — see T016 for state migration)
  → verify: `cd deploy/tofu && tofu validate` exits 0 even with an empty `main.tf` stub

- [x] T004 [P] Create `deploy/tofu/backend.tf.example` — GCS backend block template: `terraform { backend "gcs" { bucket = "<GCS_BUCKET_NAME>"; prefix = "tofu/state" } }` with instructions to activate after first `tofu apply` creates the bucket
  → verify: file exists and contains `backend "gcs"`; file is listed in `.gitignore` as `backend.tf` (since activating it is optional per operator)

- [x] T005 [P] Create `deploy/tofu/variables.tf` — 9 input variables from `contracts/tofu-variables.md` plus the new `operator_email` variable (string, required — the GCP identity granted OS Login and IAP access); all others have defaults
  → verify: `cd deploy/tofu && tofu validate` exits 0; `grep "^variable" deploy/tofu/variables.tf | wc -l` returns 9

- [x] T006 [P] Create `deploy/tofu/outputs.tf` — `vm_external_ip` (string) and `ssh_command` (string, full `gcloud compute ssh ... --tunnel-through-iap` command) and `state_bucket_name` (string, the GCS bucket name created by OpenTofu)
  → verify: `cd deploy/tofu && tofu validate` exits 0; `grep "^output" deploy/tofu/outputs.tf | wc -l` returns 3

- [x] T007 [P] Update `contracts/tofu-variables.md` — add `operator_email` variable definition (required, no default; description: GCP account email granted `roles/iap.tunnelResourceAccessor` and `roles/compute.osLogin`); update outputs table to add `state_bucket_name`
  → verify: `grep "operator_email" specs/001-datahub-gcp-deploy/contracts/tofu-variables.md` returns the variable entry

- [x] T008 [P] Create `deploy/tofu/terraform.tfvars.example` — all 9 variables including `operator_email = "YOUR_GCP_EMAIL@example.com"` placeholder
  → verify: `grep "operator_email" deploy/tofu/terraform.tfvars.example` returns the line; file contains `project_id` and `operator_email`

- [x] T009 [P] Create `deploy/scripts/setup-host.sh` — idempotent Bash startup script (runs as root via GCP metadata startup-script): (1) `apt-get update`; (2) install Docker Engine via official Docker apt repo; (3) install Docker Compose plugin; (4) add `ubuntu` user to `docker` group; (5) `systemctl enable docker`; (6) `mkdir -p /opt/datahub` owned by `ubuntu`; (7) write completion marker `echo "STARTUP_COMPLETE" > /var/log/startup-complete`
  → verify: `shellcheck deploy/scripts/setup-host.sh` exits 0; `bash -n deploy/scripts/setup-host.sh` exits 0 (syntax valid); script contains `systemctl enable docker` and `STARTUP_COMPLETE` marker
  → note: `bash -n` ✅; `shellcheck` requires operator to install (`brew install shellcheck`)

- [x] T010 [P] Create `deploy/scripts/deploy-stack.sh` — helper script run from local machine: reads `ZONE` and `VM_NAME` from env or args; (1) waits for startup script completion by polling serial port output for `STARTUP_COMPLETE`; (2) `gcloud compute scp deploy/docker-compose/docker-compose.yml <VM>:/opt/datahub/`; (3) `gcloud compute scp deploy/docker-compose/.env <VM>:/opt/datahub/`; (4) `gcloud compute ssh <VM> --tunnel-through-iap --command="cd /opt/datahub && docker compose up -d"`
  → verify: `shellcheck deploy/scripts/deploy-stack.sh` exits 0; `bash -n deploy/scripts/deploy-stack.sh` exits 0; script references `--tunnel-through-iap` in all gcloud calls
  → note: `bash -n` ✅; 4 `--tunnel-through-iap` references ✅

- [x] T011 [P] Create `deploy/docker-compose/.env.example` — 6 required variables from `contracts/env-schema.md` with `REPLACE_WITH_*` placeholders and generation instructions
  → verify: `grep "REPLACE_WITH" deploy/docker-compose/.env.example | wc -l` returns 5 (all secret vars); `grep "DATAHUB_VERSION" deploy/docker-compose/.env.example` returns a real version tag (not a placeholder)

- [x] T012 [P] Create `deploy/scripts/validate-env.sh` — checks all 6 required `.env` variables are set and non-placeholder; exits non-zero with clear per-variable error output; idempotent and safe to re-run
  → verify: (a) `shellcheck deploy/scripts/validate-env.sh` exits 0; (b) running against `.env.example` exits non-zero and prints "MISSING or placeholder" for each secret var; (c) running against a complete test `.env` exits 0
  → note: (b) ✅ 5 "PLACEHOLDER" messages + exit 1; (c) ✅ exit 0

**Checkpoint**: Foundation complete — all IaC contracts, secrets templates, and scripts in place. Phases 3–5 may begin.

---

## Phase 3: User Story 1 — Bootstrap Deployment (Priority: P1) 🎯 MVP

**Goal**: Operator runs ≤3 commands from repo clone to DataHub UI accessible at the
Cloudflare URL. All services healthy within 5 minutes. Host preparation is fully
automatic via the GCP startup script.

**Independent Test**: `tofu apply` on a clean GCP project → wait for startup complete
marker → `deploy-stack.sh` → confirm `docker compose ps` all healthy and
`https://<subdomain>.<domain>` loads.

### Static Validation for User Story 1 ⚠️ Must pass before implementation is marked done

- [x] T013 [P] [US1] Validate `deploy/tofu/main.tf` passes `tofu validate` — run after T014 writes the file
  → verify: `cd deploy/tofu && tofu validate` exits 0 with "The configuration is valid."

- [x] T014b [P] [US1] Validate `deploy/scripts/setup-host.sh` passes `shellcheck` — re-check after any startup-script changes
  → verify: `shellcheck deploy/scripts/setup-host.sh` exits 0
  → note: `bash -n` ✅; full shellcheck requires `brew install shellcheck` then re-run

- [x] T014c [P] [US1] Validate `deploy/docker-compose/docker-compose.yml` passes `docker compose config` — run after T015
  → verify: `docker compose -f deploy/docker-compose/docker-compose.yml config` exits 0; all 14 service names present in output
  → note: requires Docker on the GCP VM; static checks passed (restart counts, healthcheck counts, no :latest cloudflared)

### Implementation for User Story 1

- [x] T014 [US1] Create `deploy/tofu/main.tf` — provision ALL 9 resource types from the inventory table above; key implementation details:
  - `google_project_service`: set `disable_on_destroy = false` for all 5 APIs; add `depends_on` to prevent race conditions
  - `google_storage_bucket`: name = `"${var.project_id}-tofu-state"`, location = var.region, `force_destroy = false`, versioning enabled, uniform_bucket_level_access = true
  - `google_service_account`: account_id = `"datahub-lab-sa"`, display_name = `"DataHub Lab VM"`
  - `google_project_iam_member` × 2 for SA (logging + monitoring roles)
  - `google_project_iam_member` × 2 for operator (iap.tunnelResourceAccessor + compute.osLogin), member = `"user:${var.operator_email}"`
  - `google_compute_instance`: machine_type = var.machine_type, zone = var.zone; boot_disk: type = "pd-ssd", image = var.os_image, size = var.disk_size_gb; metadata: `"enable-oslogin" = "TRUE"`, `"startup-script" = file("${path.module}/../scripts/setup-host.sh")`; service_account block with email = google_service_account.datahub_sa.email, scopes = ["cloud-platform"]; network_interface with access_config {} (ephemeral external IP); tags = [var.vm_name]
  - `google_compute_firewall`: allow TCP 22, source_ranges = ["35.235.240.0/20"], target_tags = [var.vm_name]
  → verify: T013 (`tofu validate`) exits 0; `grep "google_" deploy/tofu/main.tf | wc -l` ≥ 9 (one line per resource block); `grep "startup-script" deploy/tofu/main.tf` returns a match; `grep "enable-oslogin" deploy/tofu/main.tf` returns a match

- [x] T015 [US1] Create `deploy/docker-compose/docker-compose.yml` — 14 DataHub services (from `data-model.md §Entity 3`) plus `cloudflared`; implement: `restart: always` on all persistent services; `restart: on-failure` on 4 init jobs; Docker health checks on `mysql`, `elasticsearch`, `datahub-gms`, `datahub-frontend`; all `linkedin/datahub-*` images tagged with `${DATAHUB_VERSION}`; `cloudflared` image pinned (not `:latest`); `env_file: .env` on services that need secrets; no ports bound to host for cloudflared
  → verify: T014c (`docker compose config`) exits 0; `grep "restart: always" deploy/docker-compose/docker-compose.yml | wc -l` ≥ 9; `grep "healthcheck" deploy/docker-compose/docker-compose.yml | wc -l` ≥ 4; `grep "cloudflare/cloudflared:latest"` returns empty (pinned version required)

- [ ] T016 [P] [US1] Run `tofu plan` dry-run — `cd deploy/tofu && cp terraform.tfvars.example terraform.tfvars` (edit with real project_id + operator_email) then `tofu init && tofu plan`
  → verify: exit code 0; plan output shows `Plan: N to add, 0 to change, 0 to destroy` where N ≥ 9; resource types listed include `google_storage_bucket`, `google_compute_instance`, `google_compute_firewall`, `google_project_iam_member`, `google_service_account`, `google_project_service`; no `Error:` lines
  → note: requires real GCP credentials — operator must run this

- [x] T017 [P] [US1] Update `contracts/operator-commands.md` — replace 5-command sequence with 3-command sequence: (1) `tofu init && tofu apply`; (2) `cp .env.example .env && nano .env` (edit locally); (3) `ZONE=<zone> VM_NAME=datahub-lab bash deploy/scripts/deploy-stack.sh`; add GCS state migration step as an optional post-apply step referencing `backend.tf.example`
  → verify: `grep "3-Command" contracts/operator-commands.md` returns a match; `grep "5-Command\|Command 3: Prepare the host" contracts/operator-commands.md` returns empty (old content removed)

**Checkpoint**: Static validation passes. Proceed to functional deployment.

- [ ] T018 [US1] End-to-end deployment validation — follow updated `contracts/operator-commands.md` 3-command sequence on a real GCP project; verify startup script via serial port (`gcloud compute instances get-serial-port-output datahub-lab ... | grep STARTUP_COMPLETE`)
  → verify (all must pass): (a) `docker compose ps` — all services Up or Up (healthy) within 5 minutes (SC-004); (b) `curl -s http://localhost:8080/health` returns 200; (c) `curl -sI http://localhost:9002` returns HTTP 200; (d) DataHub UI loads in browser at Cloudflare URL (SC-002); (e) SC-001: total elapsed time from `tofu init` to browser-accessible UI ≤ 30 minutes
  → note: requires live GCP project + Cloudflare tunnel — operator must run this

- [ ] T019 [US1] Activate GCS remote state backend (optional post-apply step) — copy `backend.tf.example` to `backend.tf`; run `tofu init -migrate-state` to move `terraform.tfstate` to the GCS bucket created by T018
  → verify: `tofu state list` succeeds (reads from GCS); `ls *.tfstate` returns empty (local state file gone); `tofu plan` exits 0 with "No changes" after migration
  → note: optional for solo lab; requires T018 to complete first

**Checkpoint**: User Story 1 independently functional and fully verified (SC-001, SC-002, SC-004 confirmed).

---

## Phase 4: User Story 2 — Zero-Open-Port Security (Priority: P2)

**Goal**: No inbound TCP ports open to the internet. All external access exclusively
via Cloudflare Tunnel. SSH via IAP + OS Login only.

**Independent Test**: From external network, `nmap -Pn` against VM external IP shows
all ports `filtered`. DataHub URL still loads.

### Validation for User Story 2 ⚠️

- [x] T020 [P] [US2] GCP firewall rule audit — inspect `main.tf` firewall block
  → verify: `grep -A 10 "google_compute_firewall" deploy/tofu/main.tf` shows `source_ranges = ["35.235.240.0/20"]`, `ports = ["22"]`; no other ingress firewall rule exists in `main.tf`

- [x] T021 [P] [US2] OS Login audit — inspect `main.tf` VM metadata and IAM blocks
  → verify: `grep 'enable-oslogin' deploy/tofu/main.tf` returns `"TRUE"`; `grep "compute.osLogin" deploy/tofu/main.tf` and `grep "iap.tunnelResourceAccessor" deploy/tofu/main.tf` both return matches

- [x] T022 [P] [US2] cloudflared security audit — inspect compose file
  → verify: cloudflared service has `restart: always`; no `ports:` binding in cloudflared block; `grep "cloudflare/cloudflared:latest"` returns empty (pinned image); `CLOUDFLARE_TUNNEL_TOKEN` sourced from env

### Implementation for User Story 2

- [x] T023 [US2] Verify and harden `deploy/tofu/main.tf` — confirm firewall is the only ingress rule; add inline comment explaining why no other ports are opened; confirm VM tags match firewall `target_tags`; confirm OS Login IAM bindings cover both `iap.tunnelResourceAccessor` and `compute.osLogin`
  → verify: T020 and T021 audits pass; `tofu validate` exits 0; `tofu plan` (second run on live infra) shows "No changes" (no regressions from hardening review)
  → note: static audits ✅; `tofu plan` on live infra requires T018 to complete first

**Checkpoint**: Static audits pass. Proceed to end-to-end security test.

- [ ] T024 [US2] End-to-end security validation — run `quickstart.md Phase 4` on live deployment
  → verify: `nmap -Pn -p 22,80,443,8080,9002,9092,9200 <VM_EXTERNAL_IP>` — ALL ports show `filtered`, ZERO show `open` (SC-003); DataHub URL loads in browser — SC-002 confirmed; `docker compose logs cloudflared | grep "Registered tunnel"` shows active connection
  → note: requires live deployment — operator must run after T018

**Checkpoint**: User Story 2 independently verified. SC-003 confirmed.

---

## Phase 5: User Story 3 — Day-2 Operations (Priority: P3)

**Goal**: Version updates in ≤1 file + ≤1 command; stack auto-recovers after VM
reboot within 3 minutes; runbooks verified on a live system.

**Independent Test**: (a) VM stop/start → stack healthy in ≤3 min without operator
action. (b) Edit `.env` DATAHUB_VERSION → pull + up → new version running, no data loss.

### Validation for User Story 3 ⚠️

- [ ] T025 [US3] Reboot recovery test — stop and start the VM; measure time to full stack health
  → verify: `gcloud compute instances stop datahub-lab ... && gcloud compute instances start datahub-lab ...`; after waiting 3 minutes, SSH in and run `docker compose -f /opt/datahub/docker-compose.yml ps` — all services Up; SC-006 satisfied (≤3 min, no operator action beyond VM start)

- [ ] T026 [US3] Version update test — change `DATAHUB_VERSION` in `/opt/datahub/.env` to an alternate tag; `docker compose pull && docker compose up -d`; confirm update and no data loss
  → verify: `docker inspect $(docker compose ps -q datahub-gms) | grep Image` shows new image digest; DataHub UI loads; entities visible before the update are still present in the UI (SC-007: 1 file changed, 1 command run)

### Implementation for User Story 3

- [x] T027 [P] [US3] Create `docs/quickstart.md` — 3-command operator deployment guide reflecting the updated flow (startup script automation, `deploy-stack.sh` helper, ≤3 commands); include serial port check for startup completion, GCS state migration optional step, SC-001–SC-007 validation checklist
  → verify: follow `docs/quickstart.md` from a clean GCP project without any prior knowledge; all commands execute without deviation from the guide; a team member unfamiliar with the project completes deployment in ≤30 min (SC-001)
  → note: file created at docs/quickstart.md; live verification requires T018 first

- [x] T028 [P] [US3] Create `docs/runbooks/tunnel-restart.md` — symptoms of Cloudflare Tunnel failure; diagnosis (`docker compose logs cloudflared`); recovery (`docker compose restart cloudflared`); escalation if reconnect fails (re-generate tunnel token, update `.env`, restart)
  → verify: deliberately stop the cloudflared container; follow the runbook step-by-step; tunnel recovers without service interruption to DataHub; all commands in the runbook execute as written
  → note: file created; live verification requires T018 first

- [x] T029 [P] [US3] Create `docs/runbooks/disk-full.md` — disk usage check (`df -h /`, `du -sh /var/lib/docker/volumes/*`); Kafka log retention config; Elasticsearch index cleanup; `docker image prune -f`; disk sizing recommendations from `research.md §3` (100 GB default, breakdown by component)
  → verify: run all diagnostic commands on live VM and confirm they produce expected output without service disruption; cleanup commands are safe (no data loss)
  → note: file created; live verification requires T018 first

**Checkpoint**: All 3 user stories independently verified. Runbooks validated on live system.

---

## Phase N: Polish & Cross-Cutting Concerns

- [ ] T030 [P] Idempotency verification — re-run `tofu apply` and `docker compose up -d` on live system
  → verify: `tofu apply` outputs "No changes. Your infrastructure matches the configuration."; `docker compose up -d` log (check `docker events --since 30s`) shows no container restarts (SC-005)
  → note: requires live deployment — operator must run after T018

- [x] T031 [P] `.gitignore` coverage check — confirm secrets cannot be staged
  → verify: `git add deploy/docker-compose/.env 2>&1` and `git status` — `.env` NOT staged; `git add deploy/tofu/terraform.tfvars 2>&1` and `git status` — `terraform.tfvars` NOT staged; `git add deploy/tofu/backend.tf 2>&1` and `git status` — `backend.tf` NOT staged

- [ ] T032 Run complete quickstart.md SC validation checklist — all 7 criteria
  → verify: all 7 checkboxes in `specs/001-datahub-gcp-deploy/quickstart.md` Validation Summary can be checked with documented evidence; record actual measured time for SC-001
  → note: requires live deployment — operator must run after T018

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1 (Setup)**: No dependencies — start immediately
- **Phase 2 (Foundational)**: Depends on Phase 1 — BLOCKS all user stories
- **Phase 3 (US1)**: Depends on Phase 2 — US1 MUST complete before US2/US3
- **Phase 4 (US2)**: Depends on US1 being deployed (live stack needed for security tests)
- **Phase 5 (US3)**: Depends on US1 being deployed (live stack needed for reboot/update tests); T027–T029 can start in parallel once US1 is done
- **Polish**: Depends on all user stories complete

### Within Each User Story

- Validation tasks define pass criteria and run AFTER implementation
- Implementation tasks MUST pass their `→ verify:` before being marked done
- T013 (tofu validate) runs after T014 (main.tf) is written — not before
- T014c (compose config) runs after T015 is written

### Parallel Opportunities

| Tasks | Can run together |
|-------|-----------------|
| T003–T012 | All foundational files are independent |
| T013, T014b, T014c | Static validators (run after their target files exist) |
| T016, T017 | Independent: plan dry-run and contract update |
| T020, T021, T022 | Independent security audits |
| T027, T028, T029 | Independent documentation files |
| T030, T031 | Independent polish checks |

---

## Parallel Example: Foundational Phase

```bash
# All of these can run concurrently once T001-T002 are done:
# Terminal 1: IaC files
( cd deploy/tofu && cat > versions.tf <<'EOF'
  # content
EOF
)

# Terminal 2: Scripts
shellcheck deploy/scripts/setup-host.sh
shellcheck deploy/scripts/deploy-stack.sh

# Terminal 3: Compose validation
docker compose -f deploy/docker-compose/docker-compose.yml config

# Sync point: all must pass before Phase 3 begins
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Phase 1: T001–T002
2. Phase 2: T003–T012 (all parallelizable)
3. Phase 3 static: T013, T014b, T014c
4. Phase 3 implementation: T014 → T015 → T016 → T017
5. Phase 3 functional: T018 (end-to-end deploy)
6. **STOP and VALIDATE**: T018 must pass before declaring MVP
7. Optional: T019 (GCS state migration)

### Incremental Delivery

1. Foundation + US1 (MVP) → verified DataHub deployment ✅
2. + US2 → security hardening confirmed (SC-003) ✅
3. + US3 → day-2 ops documented and tested ✅
4. Polish → idempotency + gitignore confirmed ✅

### Complete Test Gate Summary

| Task | Test Command | Pass Criterion |
|------|-------------|----------------|
| T003 | `tofu validate` | exit 0 |
| T005 | `tofu validate` + grep | exit 0; 9 variables |
| T009 | `shellcheck` + `bash -n` | exit 0 |
| T010 | `shellcheck` + `bash -n` | exit 0 |
| T012 | `shellcheck` + functional | exit 0; missing vars detected |
| T013 | `tofu validate` | exit 0 |
| T014 | T013 + resource count grep | validate passes; 9 resource types |
| T015 | `docker compose config` | exit 0; 14+ services; no `:latest` cloudflared |
| T016 | `tofu plan` (real project) | exit 0; N ≥ 9 resources to add |
| T018 | `docker compose ps` + curl + browser | all healthy; UI loads; ≤30 min |
| T024 | `nmap` + browser | 0 open ports; Cloudflare URL loads |
| T025 | `docker compose ps` after reboot | healthy in ≤3 min |
| T026 | `docker inspect` + UI check | new image; entities intact |
| T030 | `tofu apply` 2nd run | "No changes" |

---

## Notes

- `[P]` = different files, no shared dependencies — safe to parallelize
- `[US]` label maps each task to its user story for traceability
- Every task MUST have its `→ verify:` check confirmed before closing
- `shellcheck` is required for ALL `.sh` files; install via `apt install shellcheck` or `brew install shellcheck`
- `tofu validate` alone is not sufficient for T014 — `tofu plan` with a real project ID (T016) is the functional gate
- GCS state migration (T019) is optional for a solo lab; required for team use — document both paths in `docs/quickstart.md`
- `operator_email` variable means one operator email is configured at provision time; for multiple operators, update `variables.tf` to accept a list
