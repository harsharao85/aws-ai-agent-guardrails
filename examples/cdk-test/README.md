# CDK Test: Deploy Through Guardrails

This example proves the guardrails don't just block — they allow real infrastructure to deploy safely.

## What It Does

Deploys a minimal Lambda function through CDK with:
- **Five scoped execution policies** replacing CDK's default `AdministratorAccess`
- **Permission boundary auto-attached** to the Lambda's execution role via CDK Aspect
- **Project-namespaced role** (`${ProjectName}-test-func-role`) to satisfy the IAM scoping constraint

## Key Architectural Constraints Demonstrated

### 1. Role Naming Must Match Project Scope

The execution policy's `CreateRoleWithBoundary` statement only allows `iam:CreateRole` for
`arn:aws:iam::*:role/${ProjectName}-*`. CDK's default auto-generated role names
(e.g., `GuardrailsTestStack-TestFuncServiceRole6BEB9A81-...`) will be **denied by design**.

This is intentional — all IAM resources must live within the project namespace to enforce
blast radius control. CDK apps must use explicit `roleName` values.

### 2. Permission Boundary Must Be Applied at Stack Level

The `CreateRoleWithBoundary` statement requires `iam:PermissionsBoundary` to match the
project boundary. CDK's `--custom-permissions-boundary` bootstrap flag only applies to
CDK's own roles, not to roles your app creates.

Use `iam.PermissionsBoundary.of(this).apply(boundary)` in your stack constructor to
apply the boundary to all roles in the stack.

### 3. PassRole Is Service-Scoped

The execution policy only allows `iam:PassRole` to specific services
(Lambda, RDS, Bedrock, etc.). If your CDK app passes roles to services
not in the allow list, add them to the `PassRole` statement's condition.

## How to Use

```bash
# Prerequisites: guardrails stacks deployed, CDK bootstrapped with scoped policies

# Create a CDK project
mkdir /tmp/guardrails-test && cd /tmp/guardrails-test
cdk init app --language typescript
npm install

# Copy this stack file
cp guardrails-test-stack.ts /tmp/guardrails-test/lib/

# Deploy
cdk deploy --all --require-approval never
```

## Validation Checklist

| Check | Expected |
|-------|----------|
| CDK bootstrap with scoped policies | `cdk bootstrap` exits 0 |
| CDK deploy through bounded CFN role | `cdk deploy` exits 0 |
| Lambda role has boundary attached | `aws iam get-role --role-name ${PROJECT}-test-func-role --query Role.PermissionsBoundary` shows boundary ARN |
| Lambda function invocable | `aws lambda invoke --function-name ${PROJECT}-validation-func /tmp/out.json` returns 200 |

## Adapting for Your Project

1. Replace `testguardrails` with your `ProjectName` parameter value
2. Ensure all role names start with `${ProjectName}-`
3. Apply `PermissionsBoundary.of(this).apply(boundary)` in every stack
4. Add any additional `iam:PassedToService` entries for your services
