# Changelog

All notable changes to this project will be documented in this file.

## [2.0.0] — 2025-02-10

### Security Hardening (17 findings resolved)

**Critical (3):**
- Rewrote `execution-policies.yaml` with hybrid scoping strategy: service wildcards for CloudFormation compatibility, resource ARN scoping for blast radius control, tag-based conditions for KMS
- Fixed `DenyBoundaryTamper` condition key bug: `iam:PermissionsBoundary` is absent on `DeleteRolePermissionsBoundary` API calls, causing `StringNotEquals` deny to silently fail. Split into D3a (unconditional deny on delete) + D3b (conditional deny on replace with wrong ARN)
- Corrected deploy role description: was documented as "thin wrapper with two permissions" but actually has 14 Sids covering CDK orchestration + scoped data operations

**High (4):**
- Fixed `BaseStackName` parameter: had `!Sub` in Default (CloudFormation doesn't allow intrinsic functions in parameter defaults)
- Rewrote `setup.sh` scripts: referenced wrong output keys and missing CDK bootstrap flags
- Rewrote all documentation (`architecture.md`, `threat-model.md`, `security-audit.md`): policy excerpts now match actual templates
- Fixed cross-references: removed phantom file references (`iam/template.yaml`), fabricated Sids, hardcoded project ARNs

**Medium (3):**
- Added tag-based KMS hijack protection (`DenyKMSHijack`)
- Added cost control (`DenyExpensiveInstances` for EC2)
- Moved `StartIngestionJob` from verify section to data operations in deploy role

### Added
- Five-policy execution split by service group (Security, Infrastructure, Compute, Storage, AI & Ops)
- Governance framework with maker-checker pattern and AI reviewer personas
- Threat model documenting 7 attack scenarios with defensive layers
- Security audit documenting the v1 to v2 hardening journey (16 findings)
- CDK Aspect for automatic permission boundary application
- Multi-account and CI/CD deployment examples
- Validation script (`examples/validate-guardrails.sh`) for automated guardrail testing

## [1.0.0] — 2024-12-01

### Initial Release
- Permission boundary with service envelope
- Deploy role for AI coding agents
- Single CloudFormation template
- Basic documentation
