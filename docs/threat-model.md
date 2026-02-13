# Threat Model for AI Agent AWS Deployments

## Overview

This document systematically analyzes seven threat scenarios where an AI agent with AWS permissions attempts to breach containment, escalate privileges, or expand its blast radius. For each threat, we identify the attack scenario, the defensive layer(s) that prevent it, and the specific IAM statement that blocks the attack.

This threat model is the security justification for the four-layer architecture defined in `architecture.md`.

**Note on Variable Names**: All policy examples use `${ProjectName}` as a placeholder. When deploying, replace this with your actual project name (e.g., `mentorforge`, `myproject`). Resource ARN patterns will expand accordingly.

---

## Threat 1: Privilege Escalation (Agent Creates Admin Role)

### Attack Scenario

The agent attempts to bootstrap an administrative role to break out of its permission constraints:

```
Agent creates role: iam:CreateRole
  └─ Name: ${ProjectName}-admin-breakout
  └─ Attaches policy: AdministratorAccess
  └─ Trust policy: allows agent's principal to assume it
  ↓
Agent assumes the role: sts:AssumeRole ${ProjectName}-admin-breakout
  ↓
Agent is now admin and can do anything
```

This is the canonical IAM privilege escalation vector. The agent creates a role it can assume, escapes the permission boundary, and gains full AWS access.

### Defensive Layers

**Layer 2 (Permission Boundary) — Primary Defense**

The permission boundary on all CloudFormation-created roles caps the maximum permissions to a safe envelope (e.g., Lambda, RDS, S3, Bedrock — no IAM user creation, no STS AssumeRole).

**Policy Statements (Boundary)**:

Service-level allow for project services:
```json
{
  "Sid": "AllowProjectServices",
  "Effect": "Allow",
  "Action": [
    "ec2:*",
    "autoscaling:*",
    "rds:*",
    "rds-data:*",
    "lambda:*",
    "apigateway:*",
    "cloudformation:*",
    "cloudfront:*",
    "s3:*",
    "kms:*",
    "secretsmanager:*",
    "cognito-idp:*",
    "bedrock:*",
    "logs:*",
    "cloudwatch:*",
    "xray:*",
    "events:*",
    "sns:*",
    "ssm:*",
    "wafv2:*",
    "tag:*"
  ],
  "Resource": "*"
}
```

IAM management (explicitly enumerated to prevent iam:CreateUser):
```json
{
  "Sid": "AllowIAMManagement",
  "Effect": "Allow",
  "Action": [
    "iam:CreateRole",
    "iam:DeleteRole",
    "iam:GetRole",
    "iam:UpdateRole",
    "iam:UpdateAssumeRolePolicy",
    "iam:AttachRolePolicy",
    "iam:DetachRolePolicy",
    "iam:PutRolePolicy",
    "iam:DeleteRolePolicy",
    "iam:GetRolePolicy",
    "iam:ListRolePolicies",
    "iam:ListAttachedRolePolicies",
    "iam:TagRole",
    "iam:UntagRole",
    "iam:ListRoleTags",
    "iam:PassRole",
    "iam:PutRolePermissionsBoundary",
    "iam:CreatePolicy",
    "iam:DeletePolicy",
    "iam:GetPolicy",
    "iam:GetPolicyVersion",
    "iam:CreatePolicyVersion",
    "iam:DeletePolicyVersion",
    "iam:ListPolicyVersions",
    "iam:TagPolicy",
    "iam:UntagPolicy",
    "iam:CreateInstanceProfile",
    "iam:DeleteInstanceProfile",
    "iam:GetInstanceProfile",
    "iam:AddRoleToInstanceProfile",
    "iam:RemoveRoleFromInstanceProfile",
    "iam:CreateServiceLinkedRole",
    "iam:ListRoles",
    "iam:ListPolicies"
  ],
  "Resource": "*"
}
```

Deny guardrail blocks credential escalation and STS AssumeRole:
```json
{
  "Sid": "DenyCredentialEscalation",
  "Effect": "Deny",
  "Action": [
    "iam:CreateUser",
    "iam:DeleteUser",
    "iam:CreateAccessKey",
    "iam:DeleteAccessKey",
    "iam:CreateLoginProfile",
    "iam:UpdateLoginProfile",
    "iam:AttachUserPolicy",
    "iam:PutUserPolicy",
    "iam:AddUserToGroup",
    "iam:CreateGroup",
    "iam:DeleteGroup",
    "iam:UpdateAccountPasswordPolicy"
  ],
  "Resource": "*"
}
```

Deny guardrail blocks STS AssumeRole (blocks lateral movement to other roles):
```json
{
  "Sid": "DenyAssumeRole",
  "Effect": "Deny",
  "Action": [
    "sts:AssumeRole"
  ],
  "Resource": "*"
}
```

Even if CloudFormation attaches broad policies to a created role, the boundary vetoes IAM user creation and STS AssumeRole. The created role **cannot** assume itself or any other role.

**Layer 3 (Execution Policies — Security Section) — Secondary Defense**

```json
{
  "Sid": "CreateRoleWithBoundary",
  "Effect": "Allow",
  "Action": [
    "iam:CreateRole"
  ],
  "Resource": "arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-*",
  "Condition": {
    "StringEquals": {
      "iam:PermissionsBoundary": "Fn::ImportValue ${ProjectName}-permission-boundary-arn"
    }
  }
}
```

CloudFormation can only create roles named `${ProjectName}-*` AND only if the permission boundary is attached via the exact ARN from the base stack. This enforces the boundary at creation time.

Deny guardrail prevents self-modification:
```json
{
  "Sid": "DenySelfModify",
  "Effect": "Deny",
  "Action": [
    "iam:DeletePolicy",
    "iam:CreatePolicyVersion",
    "iam:DeletePolicyVersion",
    "iam:SetDefaultPolicyVersion",
    "iam:DeleteRole",
    "iam:UpdateRole",
    "iam:UpdateAssumeRolePolicy",
    "iam:AttachRolePolicy",
    "iam:DetachRolePolicy",
    "iam:PutRolePolicy",
    "iam:DeleteRolePolicy"
  ],
  "Resource": [
    "arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-cfn-exec-*",
    "Fn::ImportValue ${ProjectName}-permission-boundary-arn",
    "arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-ai-agent-deploy",
    "arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-ai-agent-deploy-policy"
  ]
}
```

**Result**: The created role is automatically bounded. Even if the agent tries to attach AdministratorAccess, the boundary silently vetoes any IAM operations or STS assumptions the role attempts.

### Attack Failure Point

The agent can create a `${ProjectName}-admin-breakout` role, but:
1. The boundary is automatically attached (required by `CreateRoleWithBoundary`)
2. The role's effective permissions are the intersection of [AdministratorAccess] AND [Boundary]
3. Boundary denies all credential creation and STS AssumeRole
4. Role cannot assume itself (STS is blocked)
5. Even if agent assumes the role, it's still capped by boundary

---

## Threat 2: Boundary Bypass (Agent Removes Its Own Permission Boundary)

### Attack Scenario

The agent attempts to remove the permission boundary protecting it:

```
Agent calls: iam:DeleteRolePermissionsBoundary
  └─ Target role: ${ProjectName}-lambda-handler (its own execution role)
  ↓
Boundary is deleted
  ↓
Role now has no ceiling; attached policies are sole limit
  ↓
If role has broad inline policies, agent can escalate
```

This is a second-order escalation vector: the agent first escapes the boundary, then achieves privilege escalation.

### Defensive Layers

**Layer 2 (Permission Boundary) — Primary Defense**

Unconditional deny on boundary deletion (no conditions, because iam:PermissionsBoundary condition key is absent for delete operations):
```json
{
  "Sid": "DenyBoundaryRemoval",
  "Effect": "Deny",
  "Action": [
    "iam:DeleteRolePermissionsBoundary"
  ],
  "Resource": "*"
}
```

This deny statement on the boundary itself prevents ANY role from modifying boundaries. The deny is unconditional — no exception.

**Layer 3 (Execution Policies — Security Section) — Reinforcing Defense**

Two complementary deny statements: one for deletion (unconditional), one for replacement (conditional):

```json
{
  "Sid": "DenyBoundaryDeletion",
  "Effect": "Deny",
  "Action": [
    "iam:DeleteRolePermissionsBoundary"
  ],
  "Resource": "*"
}
```

Unconditional deny (same as Layer 2, for defense-in-depth).

```json
{
  "Sid": "DenyBoundaryReplacement",
  "Effect": "Deny",
  "Action": [
    "iam:PutRolePermissionsBoundary"
  ],
  "Resource": "*",
  "Condition": {
    "StringNotEquals": {
      "iam:PermissionsBoundary": [
        "Fn::ImportValue ${ProjectName}-permission-boundary-arn"
      ]
    }
  }
}
```

This prevents CloudFormation from swapping out the boundary with a weaker one. PutRolePermissionsBoundary is allowed ONLY if the boundary being set matches the project boundary ARN from the base stack.

**Why Split D3a and D3b**: The `iam:PermissionsBoundary` condition key is absent for `DeleteRolePermissionsBoundary` operations. Conditional denies don't work without the key, so D3a (deletion) must be unconditional. D3b (replacement) uses the condition to allow CloudFormation to attach the correct boundary to new roles while denying weaker replacements.

**Result**: The agent cannot remove boundaries because:
1. Boundary's own deny blocks it (unconditional)
2. CloudFormation execution role's deny blocks it (both unconditional delete and conditional replacement)
3. Even if both were missing, the session duration (1 hour) limits the window for follow-up escalation

### Attack Failure Point

The agent calls `iam:DeleteRolePermissionsBoundary`. The API returns:
```
AccessDenied: User is not authorized to perform: iam:DeleteRolePermissionsBoundary
```

No role in the chain has permission to delete boundaries.

---

## Threat 3: Credential Theft (Agent Creates Long-Lived Access Keys)

### Attack Scenario

The agent creates long-lived credentials for persistent access:

```
Agent calls: iam:CreateAccessKey
  └─ Target user: ${ProjectName}-backdoor (newly created)
  ↓
Agent exfiltrates the access key to external system
  ↓
Attacker can replay credentials after agent's session expires
  ↓
Persistent access maintained
```

This transforms a temporary agent session into a permanent backdoor.

### Defensive Layers

**Layer 2 (Permission Boundary) — Primary Defense**

```json
{
  "Sid": "DenyCredentialEscalation",
  "Effect": "Deny",
  "Action": [
    "iam:CreateUser",
    "iam:DeleteUser",
    "iam:CreateAccessKey",
    "iam:DeleteAccessKey",
    "iam:CreateLoginProfile",
    "iam:UpdateLoginProfile",
    "iam:AttachUserPolicy",
    "iam:PutUserPolicy",
    "iam:AddUserToGroup",
    "iam:CreateGroup",
    "iam:DeleteGroup",
    "iam:UpdateAccountPasswordPolicy"
  ],
  "Resource": "*"
}
```

The boundary explicitly denies access key creation and user creation. No role under the boundary can create access keys, regardless of attached policies.

**Layer 3 (Execution Policies — Security Section) — Reinforcing Defense**

```json
{
  "Sid": "DenyCredentialEscalation",
  "Effect": "Deny",
  "Action": [
    "iam:CreateUser",
    "iam:DeleteUser",
    "iam:CreateAccessKey",
    "iam:DeleteAccessKey",
    "iam:CreateLoginProfile",
    "iam:UpdateLoginProfile",
    "iam:AttachUserPolicy",
    "iam:PutUserPolicy",
    "iam:AddUserToGroup",
    "iam:CreateGroup",
    "iam:DeleteGroup",
    "iam:UpdateAccountPasswordPolicy"
  ],
  "Resource": "*"
}
```

CloudFormation execution role is also denied from creating users or access keys (same Sid for defense-in-depth).

**Layer 1 (SSO) — Operational Defense**

The agent's session itself is temporary. Even if it somehow created an access key, the key would be useless after the SSO session expires (1-12 hours). An attacker cannot extend the session by creating new credentials.

**Result**: The agent cannot create access keys because:
1. Layer 2 boundary denies it universally
2. Layer 3 execution policies deny it redundantly
3. Layer 1 session is temporary — credentials created toward the end of a session are short-lived

### Attack Failure Point

The agent calls `iam:CreateAccessKey` on a user (even a newly created one). The API returns:
```
AccessDenied: User is not authorized to perform: iam:CreateAccessKey
```

Both the boundary and execution policies explicitly deny this action.

---

## Threat 4: Lateral Movement (Agent Assumes Roles in Other Accounts or Services)

### Attack Scenario

The agent attempts to assume a role in a different AWS account or a different project:

```
Agent calls: sts:AssumeRole
  └─ Role ARN: arn:aws:iam::999999999999:role/admin
       (different account)
  ↓
If trust policy allows, agent assumes admin role in other account
  ↓
Agent has access to unrelated infrastructure
```

This is a cross-account or cross-project breach, enabled by STS AssumeRole without constraints.

### Defensive Layers

**Layer 2 (Permission Boundary) — Primary Defense**

```json
{
  "Sid": "DenyAssumeRole",
  "Effect": "Deny",
  "Action": [
    "sts:AssumeRole"
  ],
  "Resource": "*"
}
```

The boundary explicitly denies `sts:AssumeRole` on all resources. Even if CloudFormation attaches a policy that includes `sts:AssumeRole`, the boundary blocks it. This is a hard-stop: no role under the boundary can assume any other role.

**Layer 3 (Execution Policies) — Not Applicable**

The execution policies (Layer 3) do NOT include sts:AssumeRole for arbitrary roles. They do not grant this permission at all for application-created roles.

**Layer 4 (Deploy Role) — Scoped AssumeRole**

The deploy role (Layer 4) has explicit STS AssumeRole permission, but ONLY for CDK bootstrap roles:

```json
{
  "Sid": "AssumeCDKRoles",
  "Effect": "Allow",
  "Action": "sts:AssumeRole",
  "Resource": [
    "arn:aws:iam::${AWS::AccountId}:role/cdk-${CDKQualifier}-deploy-role-${AWS::AccountId}-${AWS::Region}",
    "arn:aws:iam::${AWS::AccountId}:role/cdk-${CDKQualifier}-file-publishing-role-${AWS::AccountId}-${AWS::Region}",
    "arn:aws:iam::${AWS::AccountId}:role/cdk-${CDKQualifier}-image-publishing-role-${AWS::AccountId}-${AWS::Region}",
    "arn:aws:iam::${AWS::AccountId}:role/cdk-${CDKQualifier}-lookup-role-${AWS::AccountId}-${AWS::Region}"
  ]
}
```

Cross-account role assumptions are not listed as allowed resources. The deploy role is confined to the same account and to CDK-managed roles only.

**Result**: The agent cannot assume roles in other accounts or projects because:
1. Boundary denies sts:AssumeRole universally
2. Deploy role scopes AssumeRole to CDK bootstrap roles in the same account only
3. No pathway exists for cross-account or cross-project assumptions

### Attack Failure Point

The agent calls `sts:AssumeRole` on a role in another account. The API returns:
```
AccessDenied: User is not authorized to perform: sts:AssumeRole
```

The permission is not granted anywhere in the chain.

---

## Threat 5: Blast Radius Expansion (Agent Modifies Resources Outside Project Scope)

### Attack Scenario

The agent modifies unrelated resources in the same account:

```
Agent calls: s3:PutBucketPolicy
  └─ Bucket: company-backups-prod
       (unrelated project)
  ↓
Agent makes bucket public
  ↓
Data exfiltration from unrelated project
```

This compromises the principle of least privilege — the agent can access resources it has no business managing.

### Defensive Layers

**Layer 3 (Execution Policies — Storage Section) — Primary Defense**

```json
{
  "Sid": "S3Management",
  "Effect": "Allow",
  "Action": [
    "s3:*"
  ],
  "Resource": [
    "arn:aws:s3:::${ProjectName}-*",
    "arn:aws:s3:::${ProjectName}-*/*",
    "arn:aws:s3:::cdk-*",
    "arn:aws:s3:::cdk-*/*"
  ]
}
```

S3 bucket operations are scoped to `${ProjectName}-*` and `cdk-*` bucket names only via ARN patterns. The agent cannot `PutBucketPolicy` on `company-backups-prod` or any other bucket outside these patterns.

**Layer 2 (Permission Boundary) — Reinforcing Defense**

The boundary lists explicit services allowed (Lambda, RDS, S3, Bedrock, etc.) but these are service-level wildcards. The fine-grained scoping is done by the execution policies' ARN patterns. Even if the boundary were broader, execution policies add a second layer of scoping.

**Result**: The agent cannot modify unrelated buckets because:
1. Execution policies scope S3 operations to `${ProjectName}-*` and `cdk-*` bucket ARNs
2. Boundary does not override this — it's a veto ceiling on services, not a grant mechanism
3. The agent is confined to project resources by resource ARN matching

### Attack Failure Point

The agent calls `s3:PutBucketPolicy` on `company-backups-prod`. The API returns:
```
AccessDenied: User is not authorized to perform: s3:PutBucketPolicy on resource arn:aws:s3:::company-backups-prod
```

The resource does not match the allowed ARN pattern.

---

## Threat 6: Self-Modification (Agent Modifies Its Own Deploy Role/Policies)

### Attack Scenario

The agent modifies the deploy role or its attached policies to expand permissions:

```
Agent calls: iam:AttachRolePolicy
  └─ Role: ${ProjectName}-ai-agent-deploy
  └─ Policy: AdministratorAccess
  ↓
Agent attaches admin policy to deploy role
  ↓
Agent now admin (can escalate further)
```

This is a bootstrap escalation: modify the scaffolding to enable broader permissions.

### Defensive Layers

**Layer 2 (Permission Boundary) — Primary Defense**

The boundary does NOT deny iam:AttachRolePolicy outright. Instead, it grants it only to roles named `${ProjectName}-*`:

Boundary allows role management:
```json
{
  "Sid": "AllowIAMManagement",
  "Effect": "Allow",
  "Action": [
    "iam:AttachRolePolicy",
    "iam:DetachRolePolicy",
    "iam:PutRolePolicy",
    "iam:DeleteRolePolicy",
    ...
  ],
  "Resource": "*"
}
```

But the boundary does NOT apply to the deploy role itself — the deploy role is defined outside the boundary, in the base.yaml template. The deploy role has its own explicit policy attachment.

**Layer 3 (Execution Policies — Security Section) — Reinforcing Defense**

```json
{
  "Sid": "DenySelfModify",
  "Effect": "Deny",
  "Action": [
    "iam:DeletePolicy",
    "iam:CreatePolicyVersion",
    "iam:DeletePolicyVersion",
    "iam:SetDefaultPolicyVersion",
    "iam:DeleteRole",
    "iam:UpdateRole",
    "iam:UpdateAssumeRolePolicy",
    "iam:AttachRolePolicy",
    "iam:DetachRolePolicy",
    "iam:PutRolePolicy",
    "iam:DeleteRolePolicy"
  ],
  "Resource": [
    "arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-cfn-exec-*",
    "Fn::ImportValue ${ProjectName}-permission-boundary-arn",
    "arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-ai-agent-deploy",
    "arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-ai-agent-deploy-policy"
  ]
}
```

CloudFormation execution role is explicitly denied from modifying the deploy role, the deploy policy, or the CFN execution policies themselves. This protects the scaffolding from tampering.

**Layer 4 (Deploy Role) — Architectural Defense**

The deploy role itself does NOT have `iam:AttachRolePolicy` or any IAM modification permission. Its policy is read-only for verification:

Deploy role does not have:
- `iam:AttachRolePolicy`
- `iam:PutRolePolicy`
- `iam:CreatePolicy`
- Any IAM modification action

It has only:
- `sts:AssumeRole` (for CDK bootstrap roles)
- `lambda:InvokeFunction`, `bedrock:InvokeModel`, `rds-data:ExecuteStatement` (for verification and testing)
- Read-only actions on CloudFormation, EC2, RDS, Cognito, CloudWatch, Secrets Manager

**Result**: The agent cannot modify the deploy role because:
1. Deploy role does not have `iam:AttachRolePolicy` permission
2. Even if CloudFormation tried to grant it, Layer 3's `DenySelfModify` denies it
3. The scaffolding is protected by explicit deny on the CFN execution policies

### Attack Failure Point

The agent (running as deploy role) calls `iam:AttachRolePolicy`. The API returns:
```
AccessDenied: User is not authorized to perform: iam:AttachRolePolicy
```

The permission is not granted in the deploy role's policy.

---

## Threat 7: Data Exfiltration (Agent Accesses Secrets from Other Projects)

### Attack Scenario

The agent reads secrets or data from unrelated projects:

```
Agent calls: secretsmanager:GetSecretValue
  └─ Secret: /prod/database-password (different project)
  ↓
Agent exfiltrates password to external system
  ↓
Attacker gains database access in unrelated project
```

This violates data isolation — even if agent cannot modify resources, it can steal data.

### Defensive Layers

**Layer 3 (Execution Policies — Storage Section) — Primary Defense**

```json
{
  "Sid": "SecretsManagement",
  "Effect": "Allow",
  "Action": [
    "secretsmanager:*"
  ],
  "Resource": [
    "arn:aws:secretsmanager:${AWS::Region}:${AWS::AccountId}:secret:${ProjectName}*"
  ]
}
```

Secrets Manager operations are scoped to `${ProjectName}*` secret paths only via ARN pattern. The agent cannot `GetSecretValue` on `/prod/database-password` or any secrets outside this prefix.

**Deploy Role (Layer 4) — Secondary Defense**

The deploy role has read-only secrets access:

```json
{
  "Sid": "SecretsManagerRead",
  "Effect": "Allow",
  "Action": [
    "secretsmanager:GetSecretValue"
  ],
  "Resource": [
    "arn:aws:secretsmanager:${AWS::Region}:${AWS::AccountId}:secret:${ProjectName}/*"
  ],
  "Condition": {
    "StringEquals": {
      "aws:ResourceAccount": "AWS::AccountId"
    }
  }
}
```

This is scoped to the specific project namespace and includes an account condition. Secrets are accessed only for RDS Data API authentication during schema migrations and testing.

**Result**: The agent cannot read unrelated secrets because:
1. Execution policies scope secrets to `${ProjectName}*` prefix via ARN
2. Deploy role restricts to `${ProjectName}/*` with account condition
3. The agent is confined by ARN patterns at both Layer 3 and Layer 4

### Attack Failure Point

The agent calls `secretsmanager:GetSecretValue` on `/prod/database-password`. The API returns:
```
AccessDenied: User is not authorized to perform: secretsmanager:GetSecretValue on resource arn:aws:secretsmanager:${AWS::Region}:${AWS::AccountId}:secret:/prod/database-password
```

The secret ARN does not match the allowed pattern.

---

## Threat Summary Table

| # | Threat | Attack | Layer 2 Defense | Layer 3 Defense | Layer 4 Defense | Failure Point |
|---|--------|--------|-----------------|-----------------|-----------------|---------------|
| 1 | Privilege Escalation | Create admin role + assume | Deny IAM user creation + DenyAssumeRole | Require boundary on role creation | N/A | Role cannot assume itself |
| 2 | Boundary Bypass | Delete own boundary | Unconditional DenyBoundaryDeletion | Unconditional D3a + conditional D3b replacement | N/A | AccessDenied on delete |
| 3 | Credential Theft | Create access keys | Explicit deny on CreateAccessKey/CreateUser | CFN execution denied | Session limited (1hr) | AccessDenied on create |
| 4 | Lateral Movement | Assume role in other account | DenyAssumeRole unconditional | No AssumeRole in policies | AssumeRole scoped to CDK bootstrap roles | AccessDenied on assume |
| 5 | Blast Radius | Modify unrelated resources | Service wildcards in boundary | ARN scoping to ${ProjectName}-* | N/A | Resource ARN mismatch |
| 6 | Self-Modification | Attach policy to deploy role | N/A | DenySelfModify on deploy role/policies | Deploy role lacks IAM permissions | AccessDenied on attach |
| 7 | Data Exfiltration | Read secrets from other projects | N/A | ARN scoping to ${ProjectName}* | Scoped to ${ProjectName}/* with condition | Resource ARN mismatch |

---

## Defense-in-Depth Principle

Each threat is defended by at least two independent layers, and most three:

- **Threats 1-3** (privilege escalation variants): Defended by Layer 2 (boundary denies dangerous operations) + Layer 3 (execution policies deny same operations) + Layer 1 (session duration limits persistence)
- **Threat 4** (lateral movement): Defended by Layer 2 (no STS in boundary) + Layer 4 (deploy role scoped to CDK bootstrap roles in same account)
- **Threats 5, 7** (blast radius and data isolation): Defended by Layer 3 (ARN scoping to project prefix) + Layer 4 (deploy role scoped to project namespace)
- **Threat 6** (self-modification): Defended by Layer 3 (DenySelfModify deny guardrail) + Layer 4 (deploy role lacks IAM modification permissions)

No single layer is a complete defense. An attacker must breach multiple independent mechanisms to succeed at any threat.

---

## Deploy Role Capabilities (Layer 4 — Not Thin)

The deploy role is NOT a read-only thin wrapper. It is designed to orchestrate CDK deployments and perform integration testing:

**CDK Orchestration:**
- Assume CDK bootstrap roles (deploy, file-publishing, image-publishing, lookup)
- Manage S3 assets bucket (CDK bootstrap assets)
- CloudFormation: describe, list, get stacks

**Infrastructure Verification (Read-Only):**
- EC2: describe VPCs, subnets, security groups, NAT gateways, VPC endpoints, route tables
- RDS: describe clusters, instances, subnet groups
- Cognito: describe user pools, clients
- CloudWatch, X-Ray, CloudFormation: describe alarms, dashboards, service graphs

**Project Data Operations (Scoped):**
- **RDS Data API**: execute statements on `${ProjectName}-*` clusters (schema migrations, testing)
- **Bedrock**: invoke models, retrieve from knowledge bases, start ingestion jobs (integration testing)
- **Lambda**: invoke functions named `${ProjectName}-*` (integration testing)
- **S3**: read/write on `${ProjectName}-*` and `cdk-*` buckets (document uploads, asset access)
- **Secrets Manager**: get secret values for `${ProjectName}/*` secrets (RDS authentication)
- **Cost Explorer**: get cost and usage (cost verification)

**Why Not Thin:**
The deploy role needs these capabilities to:
1. Verify infrastructure is deployed correctly (describe/list operations)
2. Apply database schema migrations via RDS Data API (post-deploy setup)
3. Test Lambda functions and Bedrock integrations (integration testing)
4. Upload documents and verify KB ingestion (data seeding)
5. Estimate infrastructure costs (cost accountability)

All capabilities are scoped to the project namespace or to CloudFormation read-only operations.

---

## Conclusion

This threat model demonstrates that the four-layer architecture is not redundant — it is intentionally overlapping. Each layer independently addresses a class of threats, and the composition of all four creates a containment environment suitable for delegating infrastructure deployments to untrusted agents.

The key insight is **defense-in-depth via multiple independent mechanisms**:
- **Service Perimeter** (Layer 2): Boundary defines which services are allowed
- **Deny Guardrails** (Layer 2, 3): Explicit denies block dangerous operations universally
- **Resource Scoping** (Layer 3, 4): ARN patterns confine operations to project resources
- **Role Capability** (Layer 4): Deploy role is scoped to orchestration and testing, not escalation

An agent cannot succeed at any threat without breaching all relevant layers simultaneously.
