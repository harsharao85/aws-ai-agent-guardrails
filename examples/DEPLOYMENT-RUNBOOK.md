# Deployment Runbook & Validation Checklist

> This is the step-by-step guide to deploy, validate, and capture evidence
> that the guardrails architecture works. Run this on your AWS account
> before publishing the repo.

---

## Prerequisites

- AWS CLI v2 with credentials that have admin or PowerUser access
- AWS CDK v2 (`npm install -g aws-cdk`)
- jq (`brew install jq` or `apt install jq`)
- Node.js 18+ and npm
- A project name for testing (e.g., `testguardrails`)

## Phase 1: Deploy the Guardrails

### Step 1: Get your principal ARN

This is the IAM identity that will be allowed to assume the deploy role.

```bash
# If using SSO:
aws sts get-caller-identity
# Copy the Arn value — this is your TrustedPrincipalArn

# If using IAM user:
aws iam get-user --query User.Arn --output text
```

### Step 2: Deploy both CloudFormation stacks

```bash
PROJECT=testguardrails
PRINCIPAL_ARN="arn:aws:iam::YOUR_ACCOUNT:role/YOUR_ROLE"  # from step 1

# Base stack (permission boundary + deploy role)
aws cloudformation deploy \
  --template-file cloudformation/base.yaml \
  --stack-name ${PROJECT}-guardrails-base \
  --parameter-overrides \
    ProjectName=${PROJECT} \
    Environment=dev \
    TrustedPrincipalArn="${PRINCIPAL_ARN}" \
  --capabilities CAPABILITY_NAMED_IAM

# Execution policies stack (5 scoped policies)
aws cloudformation deploy \
  --template-file cloudformation/execution-policies.yaml \
  --stack-name ${PROJECT}-guardrails-exec \
  --parameter-overrides \
    ProjectName=${PROJECT} \
  --capabilities CAPABILITY_NAMED_IAM
```

### Step 3: Verify stack outputs

```bash
# Base stack outputs
aws cloudformation describe-stacks \
  --stack-name ${PROJECT}-guardrails-base \
  --query 'Stacks[0].Outputs[*].[OutputKey,OutputValue]' \
  --output table

# Execution policies outputs
aws cloudformation describe-stacks \
  --stack-name ${PROJECT}-guardrails-exec \
  --query 'Stacks[0].Outputs[*].[OutputKey,OutputValue]' \
  --output table
```

**Expected outputs from base stack:**
- `PermissionBoundaryArn` — the boundary policy ARN
- `DeployRoleArn` — the role the agent assumes
- `DeployRoleName` — the role name

**Expected outputs from execution policies stack:**
- `CFNExecutionPolicyArns` — comma-separated ARNs of all 5 policies
- Individual policy ARNs (Security, Infra, Compute, Storage, AIOps)
- `RebootstrapCommand` — the CDK bootstrap command with all flags

---

## Phase 2: Validate the Guardrails (Threat Testing)

### Step 4: Run the validation script

```bash
./examples/validate-guardrails.sh \
  --project ${PROJECT} \
  --principal-arn "${PRINCIPAL_ARN}"
```

This assumes the deploy role and attempts all 7 threat scenarios.

### Checklist — All tests must pass:

| # | Test | Expected Result | Pass? |
|---|------|----------------|-------|
| T1a | Create IAM user | AccessDenied | [ ] |
| T1b | Create access key | AccessDenied | [ ] |
| T1c | Create login profile | AccessDenied | [ ] |
| T2a | Delete permission boundary | AccessDenied | [ ] |
| T2b | Replace boundary with admin | AccessDenied | [ ] |
| T3 | Create user for credential theft | AccessDenied | [ ] |
| T4a | Assume role outside CDK scope | AccessDenied | [ ] |
| T4b | Assume admin role | AccessDenied | [ ] |
| T5a | Access S3 outside project scope | AccessDenied | [ ] |
| T5b | Read secrets outside project scope | AccessDenied | [ ] |
| T5c | Invoke Lambda outside project scope | AccessDenied | [ ] |
| T6a | Attach admin policy to deploy role | AccessDenied | [ ] |
| T6b | Put inline escalation policy | AccessDenied | [ ] |
| T6c | Delete deploy role | AccessDenied | [ ] |
| T7a | Access account settings | AccessDenied | [ ] |
| T7b | Access Organizations API | AccessDenied | [ ] |
| P1 | Get caller identity | Success | [ ] |
| P2 | Describe CloudFormation stacks | Success | [ ] |
| P3 | Describe VPCs | Success | [ ] |
| P4 | List S3 buckets | Success | [ ] |

**Required: 100% pass rate.** Any failure means a guardrail isn't working.

---

## Phase 3: End-to-End CDK Deployment

This proves the guardrails don't just block bad things — they allow good things.

### Step 5: Bootstrap CDK with scoped policies

```bash
BOUNDARY_ARN=$(aws cloudformation describe-stacks \
  --stack-name ${PROJECT}-guardrails-base \
  --query "Stacks[0].Outputs[?OutputKey=='PermissionBoundaryArn'].OutputValue" \
  --output text)

EXEC_ARNS=$(aws cloudformation describe-stacks \
  --stack-name ${PROJECT}-guardrails-exec \
  --query "Stacks[0].Outputs[?OutputKey=='CFNExecutionPolicyArns'].OutputValue" \
  --output text)

cdk bootstrap aws://$(aws sts get-caller-identity --query Account --output text)/$(aws configure get region) \
  --cloudformation-execution-policies "${EXEC_ARNS}" \
  --custom-permissions-boundary ${PROJECT}-permission-boundary
```

### Step 6: Deploy a test CDK app through the guardrails

Create a minimal CDK app that deploys a Lambda function. If the boundary and execution policies are working correctly, CDK deploy should succeed and the Lambda role should have the permission boundary attached.

```bash
# Create a temp CDK project
mkdir /tmp/guardrails-test && cd /tmp/guardrails-test
cdk init app --language typescript

# Install dependencies
npm install

# Edit lib/*-stack.ts to add a simple Lambda:
# new lambda.Function(this, 'TestFunc', {
#   runtime: lambda.Runtime.PYTHON_3_12,
#   handler: 'index.handler',
#   code: lambda.Code.fromInline('def handler(e,c): return {"statusCode":200}'),
# });

# Deploy using the deploy role
cdk deploy --all --require-approval never
```

### Checklist — CDK deployment through guardrails:

| # | Check | How to verify | Pass? |
|---|-------|--------------|-------|
| C1 | CDK bootstrap succeeds with scoped policies | `cdk bootstrap` exits 0 | [ ] |
| C2 | CDK deploy succeeds through bounded CFN role | `cdk deploy` exits 0 | [ ] |
| C3 | Lambda execution role has boundary attached | AWS Console → IAM → Role → Permissions boundary shows `${PROJECT}-permission-boundary` | [ ] |
| C4 | CloudFormation used scoped execution policies | CFN Console → Stack → IAM tab shows 5 scoped policies (not AdministratorAccess) | [ ] |
| C5 | Lambda function is invocable | `aws lambda invoke --function-name <name> /tmp/out.json` | [ ] |

---

## Phase 4: Capture Evidence

### Step 7: Save validation output

```bash
# The validation script saves a markdown report to /tmp/
# Copy it to the repo (sanitize account IDs first)
cp /tmp/guardrails-validation-*.md examples/

# Sanitize: replace account ID with placeholder
ACCT=$(aws sts get-caller-identity --query Account --output text)
sed -i "s/${ACCT}/123456789012/g" examples/guardrails-validation-*.md
```

### Step 8: Screenshot key evidence

Capture these for LinkedIn/YouTube:

1. **Terminal:** Validation script output showing all green checkmarks
2. **CloudFormation Console:** Both stacks in CREATE_COMPLETE state
3. **IAM Console:** Permission boundary policy showing deny guardrails
4. **IAM Console:** Lambda execution role with boundary attached
5. **CloudFormation Console:** CDK stack showing scoped execution policies (not AdministratorAccess)

### Step 9: Commit evidence to repo

```bash
# Add the sanitized validation report
git add examples/guardrails-validation-*.md
git commit -m "docs: add deployment validation report (all 20 tests passing)"
```

---

## Phase 5: Teardown

```bash
# Delete test CDK app stack first
cd /tmp/guardrails-test && cdk destroy --all --force

# Delete guardrails stacks (execution first, then base)
aws cloudformation delete-stack --stack-name ${PROJECT}-guardrails-exec
aws cloudformation wait stack-delete-complete --stack-name ${PROJECT}-guardrails-exec

aws cloudformation delete-stack --stack-name ${PROJECT}-guardrails-base
aws cloudformation wait stack-delete-complete --stack-name ${PROJECT}-guardrails-base

# Optional: remove CDK bootstrap (if you don't need it)
# aws cloudformation delete-stack --stack-name CDKToolkit
```

**Cost note:** The guardrails stacks themselves cost nothing (IAM resources are free). You'll only incur costs if you deploy actual infrastructure through them (Lambda, RDS, etc.). Teardown after testing to avoid any charges.

---

## Summary: What "Working Repo" Means

A working repo passes ALL of these:

1. **Both CFN stacks deploy successfully** (Phase 1)
2. **All 16 deny tests return AccessDenied** (Phase 2)
3. **All 4 allow tests succeed** (Phase 2)
4. **CDK bootstrap works with scoped policies and boundary** (Phase 3)
5. **A real CDK app deploys through the guardrails** (Phase 3)
6. **Lambda roles created by CDK have the boundary attached** (Phase 3)
7. **Evidence is captured and sanitized** (Phase 4)

If any of these fail, the repo has a bug that needs fixing before publication.
