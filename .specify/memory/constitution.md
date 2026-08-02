<!--
SYNC IMPACT REPORT
==================
Version Change: template → 1.0.0
Bump Rationale: MAJOR — first concrete constitution; all placeholders replaced with
  project-specific content for the lab-datahub DataHub completeness stack.

Modified Principles:
  - None (first version — no prior principles to rename or redefine).

Added Sections:
  - "Core Principles" (Principles I–VI)
    I.   Infrastructure-as-Code
    II.  Completeness & Data Quality First
    III. Security-First Deployment
    IV.  Observability by Default
    V.   Idempotent & Reproducible Deployments
    VI.  Simplicity & YAGNI
  - "Work Instrumentation" (Principles VII–X)
    VII.  Think Before Coding
    VIII. Simplicity First
    IX.   Surgical Changes
    X.    Goal-Driven Execution
  - "Technical Standards"
  - "Development Workflow"

Removed Sections: None (first version).

Templates Requiring Updates:
  ✅ .specify/templates/plan-template.md — "Constitution Check" comment updated to
     reference Principles I–X for this project.
  ✅ .specify/templates/spec-template.md — No structural changes required; existing
     format captures success criteria (aligns with Principle X).
  ✅ .specify/templates/tasks-template.md — No structural changes required; task
     structure already supports goal-driven verification notes (Principle X).

Follow-up TODOs: None — all placeholders resolved.
-->

# Lab DataHub Constitution

## Core Principles

### I. Infrastructure-as-Code (NON-NEGOTIABLE)

Every component of the DataHub stack MUST be managed as version-controlled code.
Manual configuration applied outside of code is prohibited in any environment.

**Mandatory Requirements:**
- All infrastructure MUST be defined in code (Terraform, Helm charts, Docker Compose,
  or equivalent IaC tools)
- Configuration changes MUST go through version control; no direct console edits in
  shared or production environments
- Secrets MUST be managed via a secrets manager (environment variables, Vault, or
  cloud-native secret stores); never committed to the repository
- Deployment artifacts MUST be pinned to explicit versions — no `latest` tags in
  production
- Rollback MUST be possible by reverting to a previous IaC state

**Rationale:** A DataHub deployment has many moving parts (GMS, MAE consumer, MCE
consumer, frontend, Elasticsearch, Kafka, MySQL). Without IaC, the actual deployed
state drifts from documented state and becomes impossible to reproduce or audit.

### II. Completeness & Data Quality First

The primary mission of this stack is ensuring DataHub captures complete, accurate, and
fresh metadata. Completeness validation MUST be built into every ingestion and
deployment workflow.

**Rules:**
- Every ingestion source MUST define a completeness baseline (expected entity count,
  mandatory fields, freshness SLA)
- Ingestion recipes MUST be validated in a staging environment before deployment to
  production
- Completeness checks MUST run after every ingestion job and alert on regression
  (missing entities, missing fields, stale metadata)
- Schema drift MUST be detected and flagged before it silently degrades metadata quality
- No ingestion pipeline is considered "done" until its completeness gate passes

**Rationale:** A DataHub instance with incomplete or stale metadata is worse than no
catalog — it creates false confidence. Completeness is a first-class deliverable, not
an afterthought.

### III. Security-First Deployment

Security MUST be considered at every layer of the stack. DataHub indexes sensitive
business metadata; unauthorized access or injection attacks can expose the data
inventory of the entire organization.

**Mandatory Requirements:**
- All inter-service communication MUST be encrypted in transit (TLS)
- Authentication MUST be enabled; anonymous access is prohibited in non-local
  environments
- Authorization policies MUST be explicitly defined — default to deny, not allow
- All secrets (API keys, DB passwords, Kafka credentials) MUST be injected at runtime;
  never baked into images or committed to source control
- Network access MUST be restricted to required ports only; the DataHub UI MUST NOT
  be publicly reachable without an authentication gateway
- Audit logging MUST be enabled for all admin operations and policy changes

**Rationale:** DataHub has access to metadata about every data asset in the
organization. A misconfigured DataHub instance can expose data lineage, ownership, and
schema information to unauthorized parties.

### IV. Observability by Default

Every component of the DataHub stack MUST expose health signals. Failures MUST be
detectable before users report them.

**Requirements:**
- All DataHub services MUST expose `/health` or equivalent readiness/liveness probes
- Ingestion job outcomes (success, failure, entity counts) MUST be logged and surfaced
  in a dashboard or alert channel
- Kafka consumer lag MUST be monitored; lag exceeding threshold MUST trigger an alert
- Elasticsearch cluster health MUST be monitored (cluster status, shard allocation,
  disk usage)
- All infrastructure changes MUST be logged with author, timestamp, and change summary
- On-call runbooks MUST reference observable signals for each known failure mode

**Rationale:** DataHub's pipeline is asynchronous. A silent Kafka consumer failure
can stall metadata updates for hours with no visible error in the UI. Observability
is the only way to detect these failures proactively.

### V. Idempotent & Reproducible Deployments

All deployment operations MUST be safely re-runnable. A second identical deployment
MUST produce the same result as the first.

**Rules:**
- `terraform apply` and `helm upgrade` MUST be idempotent — running them twice MUST
  NOT duplicate resources or cause drift
- Database migrations MUST check-before-apply; never run destructive migrations
  without an explicit confirmation gate
- Ingestion recipes MUST be idempotent — re-running MUST upsert, not duplicate, entities
- Bootstrapping scripts (Kafka topics, DataHub policies, users) MUST be idempotent
- Any `teardown` operation MUST require explicit confirmation and MUST NOT be part of
  a normal deploy pipeline

**Rationale:** Operators apply deployments under pressure (incidents, late-night
on-call). Idempotency removes the risk of double-applying a change and making things
worse.

### VI. Simplicity & YAGNI

Architectural decisions MUST be as simple as possible while meeting requirements.
Avoid premature abstraction and speculative features at the design level.

**Guidelines:**
- Start with Docker Compose before Kubernetes; add orchestration only when scale
  demands it
- Add a new service only when a concrete requirement cannot be met without it
- Three similar configuration blocks are acceptable before abstracting into a template
- Delete dead configuration; do not comment it out
- Avoid environment-specific workarounds that are not tracked as technical debt

**Complexity Justification Required For:**
- Adding a new DataHub plugin or custom ingestion connector
- Introducing a new infrastructure dependency (additional database, message broker)
- Creating shared Terraform modules or Helm library charts
- Adding a new environment tier (e.g., staging, DR)

**Rationale:** A "completeness stack" that is over-engineered is harder to debug and
slower to iterate on. Operational simplicity is a feature.

## Work Instrumentation

These principles govern **how work is conducted** day-to-day — before, during, and after
implementation. They are behavioral contracts that apply to every task, regardless of size.

### VII. Think Before Coding

All uncertainty MUST be surfaced before implementation begins. Hidden confusion produces
configuration that solves the wrong problem.

**Before implementing, you MUST:**
- State your assumptions explicitly. If uncertain, ask rather than guess.
- If multiple interpretations exist, present them — do not pick silently.
- If a simpler approach exists, name it and push back when warranted.
- If something is unclear, stop. Name what is confusing. Ask.

**Tradeoffs MUST be visible:**
- When two valid approaches exist, state both with their costs before choosing.
- Infrastructure decisions that are hard to reverse require explicit acknowledgment.
- If you are about to do something that could be done differently, say so.

**This principle is satisfied when:**
- Clarifying questions come before implementation rather than after mistakes.
- Diffs reflect a single, clear understanding of the requirement.
- No assumptions were silently baked in that required later rework.

**Rationale:** Ambiguity resolved before coding is free. Ambiguity resolved after
coding costs a rewrite. Every rework on a shared deployment stack risks production
impact.

### VIII. Simplicity First

Implementation MUST use the minimum configuration that solves the stated problem.
Speculative additions are prohibited.

**Hard rules:**
- No features beyond what was explicitly asked.
- No abstractions for single-use configuration blocks.
- No "flexibility" or "configurability" that was not requested.
- No error handling for scenarios that cannot occur given the current stack state.
- If you write 200 lines and it could be 50, you MUST rewrite it.

**The senior engineer test:**
Before submitting any implementation, ask: "Would a senior engineer say this is
overcomplicated?" If yes, simplify before proceeding.

**Note on overlap with Principle VI:** Principle VI (Simplicity & YAGNI) governs
architectural-level decisions (new services, dependencies, environments). This principle
governs implementation-level discipline (file length, scope creep within a task).

**This principle is satisfied when:**
- The diff contains no lines that cannot be traced to the stated requirement.
- No new abstractions were introduced for a single use case.
- Reviewers do not comment "this is over-engineered."

**Rationale:** A deployment stack maintained by a small team cannot afford unnecessary
complexity. Brevity is a feature.

### IX. Surgical Changes

You MUST touch only the code and configuration required to fulfill the current request.
Adjacent files are out of scope unless they are broken by your change.

**When editing existing configuration:**
- Do NOT "improve" adjacent code, comments, or formatting that you were not asked to touch.
- Do NOT refactor working configuration as a side effect of an unrelated change.
- Match existing style, even if you would write it differently.
- If you notice unrelated dead configuration or issues, mention them — do not fix them
  silently.

**When your changes create orphans:**
- REMOVE variables, outputs, or references that YOUR changes made unused.
- Do NOT remove pre-existing dead configuration unless explicitly asked.

**The traceability test:**
Every changed line MUST trace directly to the user's request. If you cannot explain
why a line was changed, revert it.

**This principle is satisfied when:**
- PRs contain no "while I was in here" changes.
- Diff reviewers can verify every changed line against the stated requirement.
- Unrelated issues are surfaced as comments, not silent fixes.

**Rationale:** Unsolicited changes are the leading cause of unexpected infrastructure
regressions and review friction. Surgical diffs are fast to review and safe to apply.

### X. Goal-Driven Execution

Every task MUST be transformed into a verifiable goal before implementation begins.
"Make it work" is not a success criterion.

**Before starting a multi-step task, state a brief plan:**
```
1. [Step] → verify: [specific check]
2. [Step] → verify: [specific check]
3. [Step] → verify: [specific check]
```

**Transform vague tasks into testable ones:**
- "Deploy DataHub" → "DataHub GMS responds to `/health` with 200 and all entities
  are visible in the UI"
- "Fix ingestion" → "Ingestion recipe completes with 0 errors and entity count
  matches the completeness baseline"
- "Update config" → "Config change applied, service restarts cleanly, and
  observability dashboard shows no new errors"

**Loop until verified:**
- Do not declare a task done until the stated success criterion passes.
- Strong success criteria allow independent execution. Weak criteria require constant
  clarification — this is a failure mode, not a workflow.

**This principle is satisfied when:**
- Every completed task has a documented check that was verified.
- No tasks are closed with "should be working" — only "verified by [check]."
- Plans are written before changes, not after.

**Rationale:** Clear success criteria eliminate the feedback loop where work is
submitted, found incomplete, revised, and resubmitted. Define done before you start.

## Technical Standards

### Technology Stack

- **Deployment**: Docker Compose (development/lab) / Kubernetes + Helm (production)
- **Infrastructure**: Terraform for cloud resources
- **DataHub Version**: Pinned (explicit tag — no `latest`)
- **DataHub Components**: GMS, MAE Consumer, MCE Consumer, Frontend, Elasticsearch,
  Kafka (Confluent / self-hosted), MySQL / PostgreSQL
- **Ingestion**: DataHub Python SDK (`acryl-datahub`) with YAML-based recipes
- **Secrets**: Environment variables / cloud-native secret store (no hardcoded values)
- **Monitoring**: DataHub built-in metrics + external alerting (Prometheus/Grafana or
  cloud-native equivalent)
- **CI/CD**: TODO — define pipeline tool when first pipeline is introduced

### Configuration Organization

```
lab-datahub/
├── deploy/                  # Deployment configurations
│   ├── docker-compose/      # Local / lab environment
│   ├── helm/                # Kubernetes Helm values
│   └── terraform/           # Cloud infrastructure
├── ingestion/               # DataHub ingestion recipes
│   ├── recipes/             # YAML recipe files per source
│   └── scripts/             # Helper scripts for ingestion
├── completeness/            # Completeness validation
│   ├── baselines/           # Expected entity/field counts per source
│   └── checks/              # Validation scripts / queries
├── docs/                    # Operational documentation
│   └── runbooks/            # On-call runbooks per failure mode
└── .specify/                # Feature specifications and planning
```

### DataHub Conventions

- Recipe files MUST be named `<source-type>-<environment>.yaml`
  (e.g., `snowflake-prod.yaml`, `postgres-staging.yaml`)
- All Terraform resources MUST include a `project` and `environment` tag
- Helm values files MUST be environment-specific
  (`values-dev.yaml`, `values-prod.yaml`)
- Completeness baselines MUST be committed alongside the recipe that populates them

## Development Workflow

### Before Implementation

1. **Think before coding** (Principle VII) — State assumptions, surface ambiguity, ask
2. **Understand the requirement** — Read spec thoroughly; ask clarifying questions
3. **Plan with verification** (Principle X) — Write a step-by-step plan with checks
4. **Get approval** — Present plan for review before significant infrastructure work

### During Implementation

1. **Branch from main** — Use `feat/`, `fix/`, `ops/` branches per naming conventions
2. **Validate in dev first** (Principle V) — Test changes in the lab environment
   before applying to shared or production environments
3. **Stay surgical** (Principle IX) — Touch only what the task requires
4. **Commit atomically** — Small, focused commits with clear messages

### Code Review Requirements

- All infrastructure changes require at least one peer review
- Security-sensitive changes (IAM, secrets, network rules) require security-focused
  review
- Completeness baseline changes require validation that the new baseline is accurate
- Breaking changes to ingestion recipes require a tested rollback plan
- Reviewers MUST verify that every changed line traces to the stated requirement
  (Principle IX)

### Commit Message Format

```
<type>(<scope>): <subject>

<body>

<footer>
```

Types: `feat`, `fix`, `ops`, `docs`, `chore`, `refactor`
Scope: `deploy`, `ingestion`, `completeness`, `terraform`, `helm`, `docs`

## Governance

### Constitution Authority

This constitution supersedes all other development practices and guidelines. When in
conflict, constitution principles take precedence.

### Amendment Process

1. **Proposal** — Document the change with rationale
2. **Review** — Team review and discussion
3. **Approval** — Requires team consensus
4. **Migration** — Update existing configuration if needed
5. **Documentation** — Update constitution version and changelog

### Versioning Policy

- **MAJOR** (X.0.0): Principle removal or backward-incompatible redefinition
- **MINOR** (0.X.0): New principle added or significant guidance expansion
- **PATCH** (0.0.X): Clarifications, wording improvements, typo fixes

### Compliance Review

- All PRs MUST verify compliance with constitution principles
- Violations require explicit justification in PR description
- Regular audits (quarterly) to identify drift from constitution

### Runtime Guidance

For day-to-day development guidance and commands, refer to:
- `CLAUDE.md` — AI assistant guidance and architecture context
- `docs/` — Technical and operational documentation
- `.specify/` — Feature specifications and planning

**Version**: 1.0.0 | **Ratified**: 2026-06-28 | **Last Amended**: 2026-06-28
