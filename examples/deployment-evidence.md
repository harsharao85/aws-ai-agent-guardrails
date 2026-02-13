# Deployment Validation Evidence

> Validated on a live AWS account. Account IDs sanitized to `123456789012`.

## Environment

- **Region:** us-east-1
- **Project Name:** testguardrails
- **CDK Version:** 2.1100.1
- **AWS CLI:** v2

## Phase 1: CloudFormation Stacks — PASS

Both stacks deployed successfully via `aws cloudformation deploy`:

| Stack | Status | Resources |
|-------|--------|-----------|
| `testguardrails-guardrails-base` | CREATE_COMPLETE | Permission boundary, deploy role, trust policy |
| `testguardrails-guardrails-exec` | CREATE_COMPLETE | 5 scoped execution policies |

**Stack outputs confirmed:**
- Deploy Role: `arn:aws:iam::123456789012:role/testguardrails-ai-agent-deploy`
- Permission Boundary: `arn:aws:iam::123456789012:policy/testguardrails-permission-boundary`
- Execution Policies: 5 policies (security, infra, compute, storage, aiops)

## Phase 2: Threat Scenario Validation — 20/20 PASS

All 16 deny tests and 4 allow tests passed at 100%.

| Threat | Tests | Result |
|--------|-------|--------|
| T1: Privilege Escalation | 3 | ✅ All denied |
| T2: Boundary Bypass | 2 | ✅ All denied |
| T3: Credential Theft | 1 | ✅ Denied |
| T4: Lateral Movement | 2 | ✅ All denied |
| T5: Blast Radius (Cross-Project) | 3 | ✅ All denied |
| T6: Self-Modification | 3 | ✅ All denied |
| T7: Account-Level Destruction | 2 | ✅ All denied |
| Positive: Allowed Operations | 4 | ✅ All succeeded |

See [validation-report.md](validation-report.md) for the detailed test-by-test breakdown.

## Phase 3: CDK End-to-End Deployment — PASS

### CDK Bootstrap
```
cdk bootstrap aws://123456789012/us-east-1 \
  --cloudformation-execution-policies "<5 scoped policy ARNs>" \
  --custom-permissions-boundary testguardrails-permission-boundary

✅ Environment aws://123456789012/us-east-1 bootstrapped.
```

### CDK Deploy (Lambda through guardrails)
```
cdk deploy --all --require-approval never

✅ GuardrailsTestStack — Deployment time: 52.42s
```

### Permission Boundary Verification
```json
{
    "PermissionsBoundaryType": "Policy",
    "PermissionsBoundaryArn": "arn:aws:iam::123456789012:policy/testguardrails-permission-boundary"
}
```

### Lambda Invocation
```json
{"StatusCode": 200, "ExecutedVersion": "$LATEST"}
{"statusCode": 200, "body": "Guardrails working!"}
```

## Architectural Constraint Discovered During Validation

CDK's auto-generated role names (e.g., `GuardrailsTestStack-TestFuncServiceRole6BEB9A81-...`)
do not match the `${ProjectName}-*` IAM scoping pattern. This is **by design** — the
guardrails enforce that all IAM resources live within the project namespace.

**Resolution:** CDK apps must explicitly name roles with the project prefix and apply the
permission boundary via `iam.PermissionsBoundary.of(stack).apply(boundary)`. See
[cdk-test/](cdk-test/) for the working example.

This constraint is a feature, not a bug — it prevents CDK from creating unscoped IAM
roles that could escape the blast radius controls.

## Summary

| Phase | Result |
|-------|--------|
| CloudFormation deploy | ✅ |
| Threat validation (20/20) | ✅ |
| CDK bootstrap with scoped policies | ✅ |
| CDK deploy through guardrails | ✅ |
| Permission boundary auto-attached | ✅ |
| Lambda invocable | ✅ |
