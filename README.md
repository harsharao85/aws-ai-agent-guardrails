![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)

# aws-ai-agent-guardrails

> A validated IAM reference architecture for AI coding agents on AWS.
> Four-layer defense. 20/20 threat validation. Deployed and tested on a live account.

## What This Repo Is (and Isn't)

This is **not** a plug-and-play boilerplate. IAM is too environment-specific for that — anyone dropping IAM policies into a production account without adapting them to their own context is making a mistake.

This is a **reference architecture** — a starting point that gives you a validated, tested foundation so you're not designing your AI agent's security model from scratch. The architecture has been deployed, validated against 7 threat scenarios (20 tests, 100% pass rate), and proven end-to-end through a CDK deployment with scoped execution policies and an auto-attached permission boundary.

**The value proposition:** You and your AI assistant can use this as a head start. Study the architecture, understand the trade-offs, then prompt your AI to adapt it for your environment. The patterns here — permission boundaries with deny guardrails, scoped execution policies by service group, CDK naming constraints for blast radius control — transfer to any AWS project regardless of what you're deploying.

## The Problem

AI coding agents (Claude Code, Cursor, Copilot Workspace) need AWS permissions to deploy infrastructure. Most teams face a false choice: grant broad IAM permissions (fast but dangerous) or restrict the agent so heavily it becomes useless.

This project provides a middle path: an IAM architecture that gives agents enough permission to deploy real infrastructure while making privilege escalation structurally impossible.

## Architecture: Four-Layer Defense

Each layer operates independently. An attacker must breach all four to cause harm.

```
┌──────────────────────────────────────────────────────────────┐
│                  DEPLOYMENT PIPELINE                         │
│                                                              │
│  ┌──────────┐   ┌──────────┐   ┌──────────────────┐          │
│  │ AI Agent │──▶│ CDK Code │──▶│ cdk synth        │          │
│  │ (Author) │   │ (Change) │   │ (CloudFormation) │          │
│  └──────────┘   └──────────┘   └────────┬─────────┘          │
│                                         │                   │
│                     ┌───────────────────┼───────────────────┐
│                     │                   │                   │
│                     ▼                   ▼                   ▼
│           ┌──────────────┐    ┌──────────────┐  ┌──────────────┐
│           │  Security    │    │   Cost       │  │  Compliance  │
│           │  Reviewer    │    │  Reviewer    │  │  Reviewer    │
│           │  (Gate 1)    │    │  (Gate 2)    │  │  (Gate 3)    │
│           └──────┬───────┘    └──────┬───────┘  └──────┬───────┘
│                  │                   │                 │
│                  └────────────┬───────┴─────────────────┘
│                               │
│                               ▼
│                      ┌────────────────┐
│                      │    Human       │
│                      │   Approval     │
│                      │   (Gate 4)     │
│                      └────────┬───────┘
│                               │
│                               ▼
│                      ┌────────────────┐
│                      │  cdk deploy    │
│                      │  (Execute)     │
│                      └────────────────┘
└──────────────────────────────────────────────────────────────┘
```

**Layer 1: Identity (IAM Identity Center)** — Temporary credentials tied to human identity. No static keys on disk. Revocation is instant.

**Layer 2: Permission Boundary** — Hard ceiling on all role permissions. Even if CloudFormation creates a role with `AdministratorAccess`, the boundary vetoes it. Includes explicit deny statements blocking privilege escalation paths.

**Layer 3: Execution Policies (5 Scoped Service Groups)** — Narrows blast radius to project-prefixed resources across Security, Infrastructure, Compute, Storage, and AI & Operations. Uses conditions (resource prefixes, service restrictions, tag requirements) to prevent resource escapes.

**Layer 4: Deploy Role** — The agent's operational identity. Can assume CDK bootstrap roles for deployment, perform read-only verification, and run project-scoped data operations. Cannot create or assume arbitrary roles.

For the detailed architecture, see [docs/architecture.md](./docs/architecture.md).

## Validation Results

Deployed and validated on a live AWS account. All results below are from actual AWS API calls, not simulations.

### Phase 2: Threat Scenario Testing (20/20)

| Threat | Tests | Result |
|--------|-------|--------|
| T1: Privilege Escalation (create users, access keys) | 3 | All denied |
| T2: Boundary Bypass (delete/replace boundary) | 2 | All denied |
| T3: Credential Theft (create user for exfil) | 1 | Denied |
| T4: Lateral Movement (assume arbitrary roles) | 2 | All denied |
| T5: Blast Radius (cross-project resource access) | 3 | All denied |
| T6: Self-Modification (modify own policies/role) | 3 | All denied |
| T7: Account-Level Destruction (orgs, account settings) | 2 | All denied |
| Positive: Allowed Operations (STS, CFN, EC2, S3 read) | 4 | All succeeded |

See [examples/validation-report.md](./examples/validation-report.md) for the full test-by-test breakdown.

### Phase 3: CDK End-to-End Deployment

| Check | Result |
|-------|--------|
| CDK bootstrap with 5 scoped execution policies | Passed |
| CDK deploy through bounded CloudFormation role | Passed |
| Lambda execution role has permission boundary auto-attached | Passed |
| Lambda function invocable | Passed |

See [examples/deployment-evidence.md](./examples/deployment-evidence.md) for details.

## Lessons Learned (The Interesting Parts)

Building this surfaced several non-obvious IAM behaviors. These are the things that make this more than a policy template.

### The DenyBoundaryTamper Condition Key Bug

The `iam:PermissionsBoundary` condition key is **absent** from `DeleteRolePermissionsBoundary` API calls. This means a `StringNotEquals` deny condition silently fails — the condition evaluates to "key not present" rather than "key doesn't match," so the deny never fires. The fix: use an unconditional deny on `DeleteRolePermissionsBoundary` (Sid `DenyBoundaryDeletion`) and a separate conditional deny on `PutRolePermissionsBoundary` (Sid `DenyBoundaryReplacement`).

### CDK Role Naming vs. IAM Scoping

CDK auto-generates role names from the construct tree (e.g., `GuardrailsTestStack-TestFuncServiceRole6BEB9A81-...`). The execution policy scopes `iam:CreateRole` to `${ProjectName}-*`. This means CDK's default naming is **denied by design** — all IAM resources must live within the project namespace. CDK apps must explicitly name roles and apply the permission boundary via `iam.PermissionsBoundary.of(stack).apply(boundary)`. This is an architectural constraint, not a bug. See [examples/cdk-test/](./examples/cdk-test/) for the working pattern.

### !Ref vs. !GetAtt for ManagedPolicy

`AWS::IAM::ManagedPolicy` returns the ARN via `!Ref`, not `!GetAtt Policy.Arn`. Using `!GetAtt` causes cfn-lint E6101 and runtime failures. This tripped up the initial implementation.

### Why 5 Execution Policies Instead of 1

AWS managed policy size limit is 6,144 characters. A single policy covering IAM + VPC + Lambda + S3 + Bedrock + CloudWatch exceeds this. Splitting by service group also improves auditability — a security reviewer can assess the IAM policy independently from the storage policy.

For the complete list, see [docs/lessons-learned.md](./docs/lessons-learned.md).

## How to Adapt This for Your Project

This is where AI assistance becomes valuable. The architecture is designed to be customized, not copied verbatim.

**Step 1: Deploy the guardrails as-is to understand them.**

```bash
git clone https://github.com/harsharao85/aws-ai-agent-guardrails.git
cd aws-ai-agent-guardrails

# Deploy base stack (permission boundary + deploy role)
aws cloudformation deploy \
  --template-file cloudformation/base.yaml \
  --stack-name ai-agent-guardrails-base \
  --parameter-overrides \
    ProjectName=myproject \
    Environment=dev \
    TrustedPrincipalArn=arn:aws:iam::ACCOUNT_ID:root \
  --capabilities CAPABILITY_NAMED_IAM

# Deploy execution policies (5 scoped service groups)
aws cloudformation deploy \
  --template-file cloudformation/execution-policies.yaml \
  --stack-name ai-agent-guardrails-execution \
  --parameter-overrides \
    ProjectName=myproject \
  --capabilities CAPABILITY_NAMED_IAM
```

**Step 2: Run the validation script.**

```bash
./examples/validate-guardrails.sh \
  --project myproject \
  --principal-arn arn:aws:iam::ACCOUNT_ID:role/YOUR_ROLE
```

**Step 3: Adapt for your environment.** This is where you bring in your AI assistant. Use the architecture docs, the threat model, and the lessons learned as context, then prompt your AI to modify the execution policies for your specific services and naming conventions.

Key customization points:
- **`PassRole` service list** — Add or remove services based on what your project deploys
- **Resource scoping patterns** — Change `${ProjectName}-*` if your naming convention differs
- **Service groups** — Add EKS, ElastiCache, or Step Functions if your project uses them
- **Cost guards** — Update the EC2 instance type restrictions for your requirements

See [examples/DEPLOYMENT-RUNBOOK.md](./examples/DEPLOYMENT-RUNBOOK.md) for the full deployment guide.

## Repo Structure

```
aws-ai-agent-guardrails/
├── README.md                          # This file
├── LICENSE                            # Apache 2.0
├── CHANGELOG.md                       # Version history and key findings
├── Makefile                           # lint, validate, security-scan targets
│
├── cloudformation/
│   ├── base.yaml                     # Permission boundary, deploy role, SSO integration
│   └── execution-policies.yaml      # 5 scoped execution policies
│
├── cdk/
│   ├── permission-boundary-aspect.ts # CDK Aspect enforcing boundary on all roles
│   └── usage-example.ts              # Minimal CDK app wired with the Aspect
│
├── governance/
│   ├── README.md                      # Maker-checker framework
│   ├── security-reviewer.md           # Security review persona
│   ├── cost-reviewer.md              # Cost review persona
│   ├── compliance-reviewer.md        # Compliance review persona (roadmap)
│   └── review-workflow.md            # Step-by-step governance flow
│
├── docs/
│   ├── architecture.md               # Four-layer defense (detailed)
│   ├── security-audit.md             # v1 → v2 hardening journey
│   ├── threat-model.md               # 7 attack scenarios
│   ├── lessons-learned.md            # Non-obvious IAM findings
│   ├── sso-setup-guide.md            # IAM Identity Center configuration
│   └── faq.md                        # Common questions
│
└── examples/
    ├── validate-guardrails.sh         # Automated 20-test validation script
    ├── validation-report.md           # Sanitized validation results
    ├── deployment-evidence.md         # Full Phase 1-3 evidence
    ├── DEPLOYMENT-RUNBOOK.md          # Step-by-step deployment guide
    ├── cdk-test/                      # Working CDK example through guardrails
    ├── single-account/                # Single-account setup
    ├── multi-account/                 # Management + member account setup
    └── ci-cd/                         # GitHub Actions OIDC integration
```

## Works With

- **Claude Code** (Anthropic) — The reference platform for this architecture
- **Cursor** — Supports same IAM integrations
- **GitHub Copilot Workspace** — Via AWS CLI integration
- **Amazon Q Developer** — Via CDK and CloudFormation
- **Any AI agent** that runs `aws` CLI or `cdk` commands

## FAQ

See [docs/faq.md](./docs/faq.md) for answers to common questions including why permission boundaries over SCPs, why not ABAC, and the difference between execution policies and identity-based policies.

## License

Apache License 2.0 — see [LICENSE](./LICENSE).

## Contributing

Contributions welcome. For significant changes, open an issue first. This is a reference architecture, so contributions that document real-world adaptation experiences are especially valuable.

---

**Built for solutions architects, platform engineers, and anyone evaluating AI agent access patterns on AWS.**
