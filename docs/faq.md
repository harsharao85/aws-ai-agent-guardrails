# FAQ: Guardrails for AI Agent AWS Deployments

---

## Q1: Why not use Service Control Policies (SCPs) instead of permission boundaries?

**A:** SCPs are account-level controls that apply to all principals. Permission boundaries are role-level controls. For AI agent deployments, boundaries are the right tool because:

1. **SCPs affect everyone in the account.** If you create an SCP that denies `iam:CreateUser`, it blocks that for all humans too (unless you add exceptions). Boundaries only affect the deploy role and CloudFormation-created roles.
2. **Boundaries enable delegation.** Other teams can deploy in the same account using different roles without triggering SCP restrictions. Boundaries allow you to say "deploy role can do X, other roles can do Y" without account-level rules.
3. **Granular per-role limits.** Different deploy roles (one per project, or one per team) can have different boundaries. SCPs don't offer that granularity.
4. **Better auditability.** CloudTrail logs which boundary was attached to which role at creation time. SCP violations are harder to trace to the responsible role.

You can use both — SCPs add organizational controls, boundaries add role-level controls — but boundaries are the primary defense for agent deployments.

---

## Q2: Why not use Attribute-Based Access Control (ABAC)?

**A:** ABAC (also called resource tagging) is powerful for large organizations, but it has tradeoffs for AI agent deployments:

**Advantages of ABAC:**
- Dynamic — you can scale to many projects just by tagging resources
- Reduces policy maintenance — one policy `Resource: *` with tag conditions covers all projects
- Enables self-service — teams can tag their own resources

**Why we chose resource ARN scoping (e.g., `mentorforge-*` patterns) instead:**
1. **Explicit is better than implicit.** A deployment policy that says "you can create mentorforge-* buckets" is immediately understandable. A policy that says "you can create buckets tagged with Project: me" requires teams to remember to tag correctly and opens the door to self-tagging escalation.
2. **Tags can be modified.** A Lambda function has permission to tag/untag resources. If the boundary allows tag-based operations, an agent could tag an unrelated resource and then access it. ARN patterns are immutable.
3. **Operational burden.** ABAC requires discipline — every resource must be tagged correctly. ARN patterns are enforced by naming convention, which is simpler and more reliable.

**Hybrid approach:** Use ARN patterns for the primary defense (scoped policies) and tags for secondary controls (e.g., `kms:PutKeyPolicy` explicitly denied on all keys NOT tagged with Project: mentorforge).

---

## Q3: Why are the execution policies split into 5 groups instead of one large policy?

**A:** Five policies (Security, Infra, Compute, Storage, AI/Ops) instead of one monolithic policy provides:

1. **Cognitive separation.** It's easier to reason about what each policy does. "Compute can create Lambda and API Gateway" vs. reviewing 200-line monolithic policy for scattered Lambda permissions.
2. **Maintenance burden.** If a new AWS action is needed, you know which policy to update based on service group. One policy requires scanning the entire file.
3. **Reduced blast radius.** If one policy has a mistake (e.g., overly broad S3 permissions), the other four are still correct. If a monolithic policy has a mistake, the entire deployment is affected.
4. **Role-based layering.** Lambda execution roles can be capped to use only Compute + Storage policies. Application-level roles don't need Security or Infra policies. Different roles can have different policy combinations.
5. **Auditability.** CloudTrail shows which policy denied an action. With separate policies, it's clear "the Storage policy denied s3:PutBucketPolicy."

---

## Q4: Why SSO over long-lived IAM access keys?

**A:** See the comparison in the architecture.md document. Short answer: temporary credentials that auto-expire and revoke in seconds vs. keys that must be individually deactivated.

| Concern | Access Keys | SSO |
|---------|-------------|-----|
| Lifetime | Permanent (rotation interval) | Auto-expire (1-12 hours) |
| Storage | Plaintext in ~/.aws/credentials | Cached token, auto-refreshed |
| Revocation | Find and deactivate specific key | Disable SSO assignment (all keys invalid) |
| Auditability | "iam_user_name" in CloudTrail | "firstname.lastname@company.com" in CloudTrail |

SSO is AWS's recommended approach for human users. Access keys are only for service-to-service authentication (CI/CD via OIDC, applications with long-running processes).

---

## Q5: Can I use this with Terraform instead of CDK?

**A:** Yes. The architecture (four-layer defense) is framework-agnostic. The IAM CloudFormation template works with any IaC tool.

**Terraform usage:**
```hcl
resource "aws_cloudformation_stack" "base" {
  name = "project-guardrails-base"
  template_body = file("${path.module}/cloudformation/base.yaml")

  parameters = {
    ProjectName         = "myproject"
    TrustedPrincipalArn = aws_iam_role.sso_role.arn
  }

  capabilities = ["CAPABILITY_NAMED_IAM"]
}

resource "aws_cloudformation_stack" "execution" {
  name = "project-guardrails-execution"
  template_body = file("${path.module}/cloudformation/execution-policies.yaml")

  parameters = {
    ProjectName = "myproject"
  }

  capabilities = ["CAPABILITY_NAMED_IAM"]
  depends_on   = [aws_cloudformation_stack.base]
}
```

Then use Terraform's AWS provider with SSO:
```hcl
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}
```

The CLI configuration is the same: `aws sso login --profile project-deploy`, then `export AWS_PROFILE=project-deploy`, then run Terraform.

---

## Q6: What if my AI agent needs a new AWS service?

**A:** Add it to the appropriate execution policy in the CloudFormation template:

1. **Identify the service group:**
   - Security: IAM-related operations
   - Infra: VPC, RDS, Cognito, networking
   - Compute: Lambda, API Gateway, CloudFormation, ECS
   - Storage: S3, KMS, Secrets Manager, CloudFront
   - AI/Ops: Bedrock, CloudWatch, WAF, EventBridge, SNS

2. **Add actions to the appropriate policy:**
   ```yaml
   CFNExecutionPolicy_Compute:
     Properties:
       PolicyDocument:
         Statement:
           - Sid: NewService
             Effect: Allow
             Action:
               - newservice:Action1
               - newservice:Action2
             Resource: "arn:aws:newservice:*:*:resource:project-*"
   ```

3. **Deploy the updated CloudFormation stack:**
   ```bash
   aws cloudformation deploy --template-file cloudformation/execution-policies.yaml --stack-name project-guardrails-execution --capabilities CAPABILITY_NAMED_IAM --region us-east-1
   ```

4. **No need to re-bootstrap CDK.** The CDK bootstrap roles reference the execution policies by ARN, which update in place.

5. **Re-test the deployment:**
   ```bash
   cdk synth
   cdk deploy
   ```

---

## Q7: Is this only for Claude Code?

**A:** No. This architecture works for any AI agent that needs AWS permissions — Claude Code, custom LLM tools, GitHub Copilot plugins, etc. The layers apply universally:

1. **Layer 1 (SSO)** applies to human users and automated systems (CI/CD)
2. **Layers 2-4** (boundary + execution policies + thin deploy role) apply to any principal that needs scoped deployments

For CI/CD (Week 4 addition), replace SSO with OIDC federation:
```yaml
GitHub:
  Actions → OIDC Provider → AssumeRoleWithWebIdentity → deploy-role
  (per-job temporary credentials)
```

The deploy role is the same; only authentication differs (SSO for humans, OIDC for CI/CD).

---

## Q8: How do I handle multi-account deployments?

**A:** Deploy the IAM CloudFormation stack in each account, then chain the deployments.

**Architecture:**
```
Management Account (IAM Identity Center)
  └─ Member Account 1 (project A)
  └─ Member Account 2 (project B)
```

**Deployment:**
1. Configure AWS CLI for both accounts:
   ```ini
   [profile project-a]
   sso_session = org
   sso_account_id = 111111111111
   sso_role_name = DeployAccess

   [profile project-b]
   sso_session = org
   sso_account_id = 222222222222
   sso_role_name = DeployAccess
   ```

2. Deploy to both accounts sequentially:
   ```bash
   AWS_PROFILE=project-a cdk deploy
   AWS_PROFILE=project-b cdk deploy
   ```

**For cross-account resources** (e.g., S3 bucket in account A accessed by Lambda in account B):
1. Deploy the IAM stack in both accounts
2. Add cross-account resource policies:
   ```json
   {
     "Effect": "Allow",
     "Principal": {
       "AWS": "arn:aws:iam::222222222222:role/deploy-role"
     },
     "Action": "s3:GetObject",
     "Resource": "arn:aws:s3:::bucket-in-account-a/*"
   }
   ```

3. Update the deploy role in account B to assume a cross-account role in account A:
   ```json
   {
     "Sid": "AssumeRoleInOtherAccount",
     "Effect": "Allow",
     "Action": "sts:AssumeRole",
     "Resource": "arn:aws:iam::111111111111:role/cross-account-access-role"
   }
   ```

The permission boundary and scoped policies still apply in each account independently.

---

## Q9: What about CI/CD pipelines?

**A:** Use OIDC federation instead of SSO. GitHub Actions (or other CI/CD) assumes the deploy role directly:

**GitHub Actions workflow:**
```yaml
name: Deploy
on: push

jobs:
  deploy:
    runs-on: ubuntu-latest
    permissions:
      id-token: write  # Required for OIDC
      contents: read

    steps:
      - uses: actions/checkout@v4

      - name: Configure AWS credentials via OIDC
        uses: aws-actions/configure-aws-credentials@v4
        with:
          role-to-assume: arn:aws:iam::ACCOUNT_ID:role/deploy-role
          aws-region: us-east-1
          role-session-name: github-actions

      - name: Deploy infrastructure
        run: cdk deploy --all
```

**How it works:**
1. GitHub Actions requests a token from GitHub's OIDC provider
2. Token includes job metadata (repo, branch, commit)
3. AWS STS exchanges token for temporary credentials
4. Credentials are scoped to `role-session-name` (cannot be assumed again)
5. All four layers still apply (SSO is replaced, but boundary + scoped policies remain)

**Trust policy for OIDC:**
```json
{
  "Effect": "Allow",
  "Principal": {
    "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
  },
  "Action": "sts:AssumeRoleWithWebIdentity",
  "Condition": {
    "StringEquals": {
      "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
    },
    "StringLike": {
      "token.actions.githubusercontent.com:sub": "repo:myorg/myrepo:ref:refs/heads/main"
    }
  }
}
```

---

## Q10: How do I audit what the AI agent did?

**A:** Use CloudTrail and CloudWatch Logs.

**CloudTrail events:**
```bash
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=Username,AttributeValue=claude_deploy_user \
  --start-time 2024-01-01 \
  --region us-east-1
```

Output shows:
- **EventName:** The AWS action (e.g., CreateFunction, PutBucketPolicy)
- **Username:** The SSO user identity (e.g., alice@company.com)
- **Resources:** What was modified
- **RequestParameters:** The exact parameters
- **ResponseElements:** What was created/modified

**Identifying agent actions:**
- SSO sessions show `UserAgent: aws-cli` (if agent uses AWS CLI) or `aws-sdk` (if using SDK)
- For CI/CD, GitHub Actions sessions show `UserAgent: GitHub-Hookshot` or `github.com/actions`

**Lambda execution logs:**
- Set `TRACE_ENABLED=True` in Lambda environment
- CloudWatch Logs show every decision, resource accessed, error encountered
- Use `aws logs tail /aws/lambda/mentorforge-* --follow` to monitor in real-time

**Example query:**
```bash
aws logs filter-log-events \
  --log-group-name /aws/lambda/mentorforge-chat-handler \
  --filter-pattern "AccessDenied" \
  --start-time $(($(date +%s)*1000 - 3600000)) \
  --region us-east-1
```

Shows any access denied errors from the past hour, useful for detecting permission boundary violations or scoping issues.

---

## Q11: What if the agent makes a deployment mistake?

**A:** The blast radius is contained by the four layers:

1. **Layer 1 (SSO):** If the agent accidentally creates a bad stack, the human can immediately revoke its credentials by disabling the SSO assignment.

2. **Layer 2 (Boundary):** Even if the stack creates a role with broad policies, the boundary caps it.

3. **Layer 3 (Scoped Policies):** Even if a role has broad inline policies, it can only touch mentorforge-prefixed resources.

4. **Layer 4 (Thin Deploy Role):** The agent cannot modify resources directly — it can only trigger CloudFormation. CloudFormation has its own rollback.

**Remediation:**
```bash
# Check what happened
aws cloudformation describe-stack-resources --stack-name mentorforge-chat-handler

# Rollback the stack
aws cloudformation delete-stack --stack-name mentorforge-chat-handler

# Or update with corrected template
aws cloudformation update-stack --stack-name mentorforge-chat-handler --template-body file://corrected.json
```

The scoped policies ensure the agent can't touch unrelated stacks or resources outside mentorforge namespace.

---

## Q12: Can I use the same permission set for multiple users?

**A:** Yes. The permission set is just a template. Multiple users can be assigned to it:

```
Permission Set: DeployAccess
  └─ alice@company.com (user)
  └─ bob@company.com (user)
  └─ devops-team (group)
```

All three can assume the deploy role. To revoke access for one user, remove their assignment:

```
IAM Identity Center → AWS accounts → member account → Manage users and groups → Remove alice@company.com
```

Access is revoked within 1 minute. The permission set remains, and other users continue deploying.

---

## Q13: What's the minimum permission boundary?

**A:** The minimum boundary depends on your use case. The example covers most AWS infrastructure patterns:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "lambda:*",
        "apigateway:*",
        "rds:*",
        "bedrock:*",
        "s3:*",
        "cloudformation:*",
        "ec2:*",
        "logs:*",
        "cloudwatch:*"
      ],
      "Resource": "*"
    },
    {
      "Effect": "Deny",
      "Action": [
        "iam:*",
        "sts:AssumeRole",
        "organizations:*"
      ],
      "Resource": "*"
    }
  ]
}
```

This is **too permissive** — it still allows escalation within the allowed services. The full boundary in the architecture.md document is tighter. Start with the full boundary and relax only if you have specific needs.

---

## Q14: How often do I need to re-authenticate?

**A:** SSO credentials auto-refresh up to the session duration limit (1 hour by default):

```bash
# First login (opens browser)
aws sso login --profile project-deploy

# Subsequent calls auto-refresh
aws sts get-caller-identity --profile project-deploy  # Uses cached token
# ... 10 minutes later ...
aws sts get-caller-identity --profile project-deploy  # Still uses cached token, refreshed
# ... 60 minutes later ...
aws sts get-caller-identity --profile project-deploy  # Expired; prompts for re-login
```

For deployments:
```bash
aws sso login --profile project-deploy
cdk deploy  # 30 minutes; uses cached token
# Token is still valid; CloudFormation continues
```

If a deployment exceeds 1 hour, the human should investigate why. Re-login and rerun:
```bash
aws sso login --profile project-deploy
cdk deploy --hotswap  # Re-uses CloudFormation stack, faster
```

---

## Summary

This architecture is designed to be:
- **Simple:** Four layers, each with a clear purpose
- **Agnostic:** Works with any IaC tool, any AI agent, any team size
- **Auditable:** CloudTrail shows exactly what the agent did and who authorized it
- **Revocable:** Cut off access in seconds by disabling SSO assignment
- **Layered:** No single point of failure; multiple independent defenses

Use it as a template, adapt it to your needs, and audit regularly.
