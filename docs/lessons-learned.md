# Lessons Learned

> Non-obvious findings from building, deploying, and validating the guardrails architecture.
> These are the things that documentation alone wouldn't have taught — they came from
> iterating on a live AWS account and debugging real deployment failures.

## IAM Evaluation Logic

### 1. The DenyBoundaryTamper Condition Key Absence

**Finding:** The `iam:PermissionsBoundary` condition key is not present in
`DeleteRolePermissionsBoundary` API calls. This is an AWS behavior, not a bug in
this project, but it has significant security implications.

**What happens:** If you write a deny statement like:
```yaml
- Effect: Deny
  Action:
    - iam:DeleteRolePermissionsBoundary
    - iam:PutRolePermissionsBoundary
  Condition:
    StringNotEquals:
      iam:PermissionsBoundary: arn:aws:iam::123456789012:policy/my-boundary
```

The `PutRolePermissionsBoundary` deny works correctly — it blocks replacing the boundary
with a different one while allowing re-application of the same boundary.

But `DeleteRolePermissionsBoundary` silently passes through. The condition key is absent
from the API call (there's no boundary being *set*, only removed), so `StringNotEquals`
evaluates as "key not present" → condition not met → deny doesn't fire.

**Fix:** Split into two statements:
- `DenyBoundaryDeletion`: Unconditional deny on `iam:DeleteRolePermissionsBoundary`
- `DenyBoundaryReplacement`: Conditional deny on `iam:PutRolePermissionsBoundary`

**Impact:** Without this fix, an AI agent could strip the permission boundary from any
role it has access to, then operate without the security ceiling. This is a critical
escalation path that most IAM documentation doesn't cover.

### 2. !Ref vs. !GetAtt for AWS::IAM::ManagedPolicy

**Finding:** `AWS::IAM::ManagedPolicy` returns the policy ARN via `!Ref`, not
`!GetAtt Policy.Arn`. This is inconsistent with most other AWS resources where
`!Ref` returns a name/ID and `!GetAtt` returns the ARN.

**What happens:** Using `!GetAtt CFNExecSecurity.Arn` in CloudFormation causes
cfn-lint error E6101 and deployment failures. The correct syntax is
`!Ref CFNExecSecurity` which returns the full ARN.

**Why it matters:** When building comma-separated ARN lists in `!Sub` strings,
you need `${CFNExecSecurity}` not `${CFNExecSecurity.Arn}`.

### 3. IAM Policy Deny Evaluation Order

**Finding:** Explicit denies in any policy (identity-based, resource-based, permission
boundary, or SCP) override all allows. But the *scope* of the deny matters.

In this architecture, `DenySelfModify` blocks modification of the guardrail resources
themselves (the deploy role, execution policies, and permission boundary). But it
scopes these denies to specific resource ARNs. This means `ManageRoles` can still
allow `DetachRolePolicy` on project-prefixed roles while `DenySelfModify` blocks
it on the guardrail roles. The deny and allow coexist because they target different
resources.

This is fundamental to the architecture: the same IAM actions (like `iam:DeleteRole`)
are allowed for project roles but denied for guardrail roles. Resource-level scoping
makes this possible.

## CDK Integration

### 4. CDK Role Naming vs. IAM Scoping Constraints

**Finding:** CDK generates role names from the construct tree path:
`{StackName}-{ConstructId}{Hash}-{Suffix}`. For example:
`GuardrailsTestStack-TestFuncServiceRole6BEB9A81-5yIKL1T3gQdP`

The execution policy restricts `iam:CreateRole` to `${ProjectName}-*`. CDK's
auto-generated names don't match this pattern.

**Why this is a feature, not a bug:** The naming constraint enforces blast radius
control. If CDK could create roles with arbitrary names, those roles could
potentially operate outside the project scope.

**Fix:** CDK apps must:
1. Explicitly name all roles with the project prefix: `roleName: '${projectName}-my-role'`
2. Apply the permission boundary at stack level: `iam.PermissionsBoundary.of(this).apply(boundary)`

See `examples/cdk-test/guardrails-test-stack.ts` for the working pattern.

### 5. CDK Bootstrap --custom-permissions-boundary Scope

**Finding:** The `--custom-permissions-boundary` flag in `cdk bootstrap` only applies
the boundary to CDK's own infrastructure roles (DeployRole, FilePublishingRole,
CloudFormationExecutionRole, LookupRole). It does **not** auto-apply the boundary
to roles created by your CDK app.

**Fix:** Use `iam.PermissionsBoundary.of(stack).apply(boundary)` in every stack
constructor. Alternatively, write a CDK Aspect that traverses the construct tree
and applies the boundary to all `iam.Role` nodes. See `cdk/permission-boundary-aspect.ts`.

### 6. CloudFormation Rollback Permissions

**Finding:** When a CDK deployment fails, CloudFormation attempts to roll back by
deleting the resources it just created. If those resources are IAM roles that
failed to create properly, CloudFormation needs `iam:DetachRolePolicy` and
`iam:DeleteRole` permissions on those roles.

If the role name doesn't match the project prefix (e.g., because CDK used
auto-generated naming), the execution policy's `ManageRoles` statement doesn't
cover it, and CloudFormation enters `ROLLBACK_FAILED` state.

**Mitigation:** Always use explicit, project-prefixed role names. If a stack does
enter `ROLLBACK_FAILED`, use `aws cloudformation delete-stack --retain-resources`
to skip the problematic resource, then clean up manually.

## Validation Testing

### 7. S3 Error Codes vs. IAM Deny Patterns

**Finding:** When testing cross-project S3 access, the expected `AccessDenied` error
isn't always what AWS returns. If the bucket doesn't exist, S3 returns
`NoSuchBucket` (not `AccessDenied`). If using `s3api head-bucket`, a non-existent
bucket returns `404 Not Found`.

**Why it matters:** A naive validation script that only checks for `AccessDenied`
will flag these as test failures even though the guardrail is working — the agent
can't access the resource regardless of the specific error.

**Fix:** The validation script uses a two-tier approach:
1. Known denial patterns (AccessDenied, Forbidden, NoSuchBucket, etc.) → PASS
2. Any other failure → still PASS (the agent was blocked), but logged with the actual error
3. Only a command **success** is a genuine FAIL

This eliminates false negatives from service-specific error variations.

### 8. Secrets Manager: ResourceNotFoundException vs. AccessDenied

**Finding:** Similar to S3, `aws secretsmanager get-secret-value` for a non-existent
secret returns `ResourceNotFoundException`, not `AccessDenied`. The IAM deny is
working (the agent can't access secrets outside the project scope), but the error
code differs from what a pure IAM deny would produce.

This is because the IAM evaluation allows the `secretsmanager:GetSecretValue` action
(it's within the permission boundary's service envelope), but Secrets Manager's own
resource check fires first — the secret doesn't exist, so the service returns
`ResourceNotFoundException` before IAM resource-level policy evaluation occurs.

## Architecture Decisions

### 9. Hybrid Scoping Strategy

**Decision:** Use service wildcards for action coverage + resource ARN scoping for
blast radius + tag-based conditions for KMS.

**Why not pure ABAC (tag-based)?** Tags can be modified. If an agent can tag a
resource with the project tag, it can bring that resource into its own scope.
ARN-based scoping with `${ProjectName}-*` prefixes is harder to circumvent because
the agent can't rename AWS resources.

**Why not pure ARN scoping?** Some resources have auto-generated IDs (VPC IDs,
KMS key IDs, API Gateway IDs, CloudWatch metric namespaces). ARN scoping isn't
practical for these. Tag-based conditions fill the gap for KMS; service-level
wildcards with permission boundary caps handle the rest.

### 10. The Teardown Dependency Chain

**Finding:** Deleting the guardrails stacks has a specific order dependency:
1. Delete CDK app stacks first (they reference execution policies)
2. Re-bootstrap CDK with default `AdministratorAccess` (detaches scoped policies from CFN execution role)
3. Delete execution policies stack
4. Delete base stack (permission boundary must not be attached to any role)
5. If base stack fails to delete, manually detach the boundary from CDK bootstrap roles first

Skipping steps causes `DELETE_FAILED` states that require manual intervention.
The DEPLOYMENT-RUNBOOK documents this sequence.
