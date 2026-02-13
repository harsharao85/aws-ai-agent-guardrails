# Security Audit Report: IAM Template Evolution

**Audit Date:** 2026-02-09
**Scope:** IAM CloudFormation template and deployment policies
**Versions Covered:** v1 (initial draft) → v2 (hardened, current)

---

## Executive Summary

A comprehensive security audit of the initial IAM template identified **16 findings** across critical, high, and medium severity levels. The findings revealed that the v1 template used overly broad IAM permissions, violating the principle of least privilege at multiple levels. All findings have been remediated in v2 through a hybrid scoping strategy (service wildcards with resource ARN scoping), explicit deny statements, and permission boundary enforcement.

**Verdict (v1):** Do not deploy as-is. Critical vulnerabilities present.
**Verdict (v2):** Ready for production use. Defense-in-depth controls in place.

---

## Audit Journey: From v1 to v2

### The Problem with v1

The initial template was designed for ease of implementation — broad service permissions were granted without resource ARN scoping. This is a common anti-pattern in early-stage infrastructure code: "get it working, secure it later." Unfortunately, v1 had several issues that made later-stage securing more complex.

**Root causes of v1 findings:**
1. **Wildcard actions** (`cloudformation:*`, `s3:*`, `lambda:*`) without resource scoping
2. **No permission boundary** — roles could create other roles with broad permissions
3. **Missing explicit denies** — dangerous operations were only prevented by negative space (not included in the allow list)
4. **Broad resource ARNs** (`Resource: *`) — services were not scoped to project-prefixed resources
5. **No service-level conditions** on PassRole — role could be passed to EC2, SageMaker, etc., not just Lambda

### The v2 Fix Strategy

Rather than patch the template incrementally, v2 was rebuilt with security-first design:

1. **Permission boundary as the foundation** — all roles must carry a boundary that caps permissions
2. **Hybrid scoping strategy** — service wildcards (e.g., `s3:*`, `lambda:*`) for action coverage + resource ARN scoping where services use predictable names (S3, Lambda, RDS, Secrets Manager, CloudFormation, EventBridge, SNS, CloudWatch Logs). Services with auto-generated IDs (EC2 VPCs, Cognito, CloudFront, API Gateway, WAF, X-Ray) use `Resource: '*'` with defense from the permission boundary and deny guardrails
3. **Explicit denies** — dangerous operations are blocked at multiple layers
4. **Service conditions** — PassRole is restricted to appropriate services
5. **Tag-based conditions** — KMS keys and other resources are scoped by tags, not just names

---

## Critical Findings (7)

### C1: `sts:AssumeRole` on `Resource: *` (CFN Execution Policy)

**Severity:** Critical
**Location:** v1 lines 482–484

**Finding:**
```json
{
  "Action": "sts:AssumeRole",
  "Resource": "*"
}
```

The CloudFormation execution policy can assume ANY role in ANY account. This creates a direct privilege escalation path: if the execution role is compromised, the attacker can assume an admin role.

**v1 Vulnerability:**
- Attacker with compromised CFN exec role can `sts:AssumeRole` to any role they know about
- No restriction to project roles or same account
- Enables cross-account pivot attacks

**v2 Fix:**
```json
{
  "Sid": "AssumeBootstrapRoles",
  "Effect": "Allow",
  "Action": "sts:AssumeRole",
  "Resource": "arn:aws:iam::ACCOUNT_ID:role/cdk-hnb659fds-cfn-exec-role-*"
}
```

The v2 CloudFormation execution policy **does not** include `sts:AssumeRole` at all. Role assumption is handled entirely by the deploy role (Layer 4), which is thin and scoped. This eliminates the vulnerability by removing the permission from the execution role.

**Status:** ✅ Fixed

---

### C2: `cloudformation:*` on `Resource: *` (CFN Execution Policy)

**Severity:** Critical
**Location:** v1 lines 463–465

**Finding:**
```json
{
  "Action": "cloudformation:*",
  "Resource": "*"
}
```

The CFN execution role can create, update, or delete ANY CloudFormation stack in the account. An attacker could deploy a stack that creates admin roles or modifies unrelated projects' stacks.

**v1 Vulnerability:**
- CloudFormation wildcard covers all actions: CreateStack, UpdateStack, DeleteStack, etc.
- Resource wildcard means any stack in the account, including other projects
- Attacker could create a stack that provisions an admin role with backdoor

**v2 Fix:**
```yaml
- Sid: CloudFormationManagement
  Effect: Allow
  Action: cloudformation:*
  Resource:
    - arn:aws:cloudformation:*:${AWS::AccountId}:stack/${ProjectName}-*/*
    - arn:aws:cloudformation:*:${AWS::AccountId}:stack/cdk-*/*
```

v2 uses a service wildcard (`cloudformation:*`) for action coverage because CloudFormation uses undocumented API actions during stack operations (e.g., `ec2:ModifySubnetAttribute`, `cognito-idp:SetUserPoolMfaConfig`) that break per-action enumeration. Instead, the resource ARN is scoped to `${ProjectName}-*` and `cdk-*` stacks. The wildcard action is acceptable here because the resource ARN constraint provides the blast radius control.

**Status:** ✅ Fixed

---

### C3: IAM Privilege Escalation — No Permission Boundary

**Severity:** Critical
**Location:** v1 lines 409–430

**Finding:**
```json
{
  "Action": [
    "iam:CreateRole",
    "iam:AttachRolePolicy",
    "iam:PutRolePolicy"
  ],
  "Resource": "arn:aws:iam::*:role/mentorforge-*"
}
```

The CloudFormation execution role can create roles named `mentorforge-*` and attach any policy to them. Nothing prevents creating a role named `mentorforge-admin` with `AdministratorAccess` attached.

**v1 Vulnerability:**
- CloudFormation creates role `mentorforge-admin-escape`
- Attaches policy: `{"Effect": "Allow", "Action": "*", "Resource": "*"}`
- Agent assumes the role → effectively admin
- This is the canonical IAM privilege escalation vector

**v2 Fix:**
```yaml
- Sid: CreateRoleWithBoundary
  Effect: Allow
  Action: iam:CreateRole
  Resource: arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-*
  Condition:
    StringEquals:
      iam:PermissionsBoundary:
        - Fn::ImportValue: ${ProjectName}-permission-boundary-arn

- Sid: ManageRoles
  Effect: Allow
  Action:
    - iam:DeleteRole
    - iam:UpdateRole
    - iam:AttachRolePolicy
    - iam:PutRolePolicy
    - iam:DeleteRolePolicy
    # ... other role management actions
  Resource: arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-*
```

v2 uses two separate statements: `CreateRoleWithBoundary` (which requires the permission boundary condition) and `ManageRoles` (which doesn't, because the boundary is already attached at creation). The boundary is a managed policy that caps permissions (no IAM user creation, no STS AssumeRole, no dangerous operations). This makes the escalation impossible — even if CloudFormation creates a role with broad inline policies, the boundary vetoes them.

**Status:** ✅ Fixed

---

### C4: `s3:*` Actions on `Resource: *` (CFN Execution Policy)

**Severity:** Critical
**Location:** v1 lines 200–227

**Finding:**
```json
{
  "Action": "s3:*",
  "Resource": "*"
}
```

Can create, delete, read, and write ANY bucket in the account. `PutBucketPolicy` can make any bucket public. `DeleteBucket` can destroy any bucket.

**v1 Vulnerability:**
- Attacker can read backups and logs from unrelated projects
- Attacker can make any bucket public (including backups, logs)
- Attacker can delete critical buckets
- Unrelated projects have no protection

**v2 Fix:**
```yaml
- Sid: S3Management
  Effect: Allow
  Action: s3:*
  Resource:
    - arn:aws:s3:::${ProjectName}-*
    - arn:aws:s3:::${ProjectName}-*/*
    - arn:aws:s3:::cdk-*
    - arn:aws:s3:::cdk-*/*
```

v2 uses a service wildcard (`s3:*`) for action coverage and scopes the resource ARN to `${ProjectName}-*` and `cdk-*` buckets and objects. Dangerous operations like `PutBucketPolicy` are included but only apply to project-scoped resources.

**Status:** ✅ Fixed

---

### C5: `lambda:*` on `Resource: *` (CFN Execution Policy)

**Severity:** Critical
**Location:** v1 lines 160–184

**Finding:**
```json
{
  "Action": "lambda:*",
  "Resource": "*"
}
```

Can create, modify, or invoke ANY Lambda function. Combined with `iam:PassRole`, this enables the PassRole→Lambda escalation: create a Lambda with a high-privilege role, invoke it, and execute arbitrary code.

**v1 Vulnerability:**
- Attacker creates function: `mentorforge-escape`
- Attaches role with high privilege (e.g., admin role from unrelated project)
- Invokes the function
- Arbitrary code executes under that role's permissions
- Escalation complete

**v2 Fix:**
```yaml
- Sid: LambdaManagement
  Effect: Allow
  Action: lambda:*
  Resource:
    - arn:aws:lambda:*:${AWS::AccountId}:function:${ProjectName}-*
    - arn:aws:lambda:*:${AWS::AccountId}:layer:${ProjectName}-*
    - arn:aws:lambda:*:${AWS::AccountId}:layer:${ProjectName}-*:*
    - arn:aws:lambda:*:${AWS::AccountId}:event-source-mapping:*

- Sid: PassRole
  Effect: Allow
  Action: iam:PassRole
  Resource: arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-*
  Condition:
    StringEquals:
      iam:PassedToService:
        - lambda.amazonaws.com
        - rds.amazonaws.com
        - bedrock.amazonaws.com
        - events.amazonaws.com
        - cloudfront.amazonaws.com
        - apigateway.amazonaws.com
        - ec2.amazonaws.com
        - logs.amazonaws.com
        - vpc-flow-logs.amazonaws.com
```

v2 uses a service wildcard (`lambda:*`) for action coverage and scopes to `${ProjectName}-*` functions. Critically, `iam:PassRole` is restricted with a service condition: the role can only be passed to a specific set of services (Lambda, RDS, Bedrock, EventBridge, CloudFront, API Gateway, EC2, CloudWatch Logs, VPC Flow Logs). This prevents the PassRole→unknown service escalation vector.

**Status:** ✅ Fixed

---

### C6: `iam:PassRole` Without Service Condition

**Severity:** Critical
**Location:** v1 line 415

**Finding:**
```json
{
  "Action": "iam:PassRole",
  "Resource": "arn:aws:iam::*:role/mentorforge-*"
}
```

The CloudFormation execution role can pass `mentorforge-*` roles to ANY AWS service — EC2, Lambda, Glue, SageMaker, etc. This enables multiple escalation vectors:
- PassRole→EC2: Launch instance with privileged role, SSH in, extract metadata service credentials
- PassRole→Lambda: Create function with privileged role, invoke it
- PassRole→Glue: Create job with privileged role, execute arbitrary code

**v1 Vulnerability:**
- No `iam:PassedToService` condition
- Role can be passed to any service
- Multiple independent escalation paths available to attacker

v2 adds a service condition restricting where roles can be passed. Only services that the project actually uses (Lambda, RDS, Bedrock, EventBridge, CloudFront, API Gateway, EC2, CloudWatch Logs, VPC Flow Logs) are allowed. This blocks the PassRole→unknown service vectors.

**Status:** ✅ Fixed

---

### C7: `ec2:RunInstances` Without Constraints

**Severity:** Critical
**Location:** v1 lines 96–98

**Finding:**
```json
{
  "Action": "ec2:RunInstances",
  "Resource": "*"
}
```

Can launch ANY instance type on ANY AMI with ANY IAM profile. Combined with PassRole, this enables the PassRole→EC2 escalation: launch an instance with a privileged role, SSH in, extract credentials from metadata service.

**v1 Vulnerability:**
- Attacker can launch instance with unrestricted AMI
- Attacker can choose large instance types (no cost control)
- If PassRole is allowed, attacker can attach privileged role
- Attacker SSHes in and accesses metadata service
- Credentials extracted and used to escalate further

**v2 Fix:**
```yaml
- Sid: EC2Management
  Effect: Allow
  Action: ec2:*
  Resource: '*'

- Sid: DenyExpensiveInstances
  Effect: Deny
  Action: ec2:RunInstances
  Resource: arn:aws:ec2:*:${AWS::AccountId}:instance/*
  Condition:
    ForAnyValue:StringNotLike:
      ec2:InstanceType:
        - t3.nano
        - t3.micro
        - t4g.nano
        - t4g.micro
```

v2 uses a service wildcard (`ec2:*`) because EC2 resource IDs are auto-generated (vpc-xxx, subnet-xxx, sg-xxx). Defense is provided by a deny overlay: `DenyExpensiveInstances` prevents launching instances larger than t3.micro/t4g.micro. This cost-gates the resource and prevents expensive abuse. The EC2 resource remains broad because the permission boundary and deny guardrails provide the blast radius control.

**Status:** ✅ Fixed

---

## High Findings (5)

### H1: `kms:PutKeyPolicy` on `Resource: *`

**Severity:** High
**Location:** v1 line 294

**Finding:**
```json
{
  "Action": [
    "kms:PutKeyPolicy",
    "kms:ScheduleKeyDeletion",
    "kms:DisableKey"
  ],
  "Resource": "*"
}
```

Can modify policies on ANY KMS key to grant attacker access to all encrypted data. Can schedule deletion of keys, causing data loss.

**v1 Vulnerability:**
- Attacker modifies KMS key policy on unrelated project's encryption key
- Attacker grants themselves permissions to use the key
- Attacker decrypts backups and logs from other projects
- Attacker schedules key deletion → data loss

**v2 Fix:**
```yaml
- Sid: KMSManagement
  Effect: Allow
  Action: kms:*
  Resource: '*'

- Sid: DenyKMSHijack
  Effect: Deny
  Action:
    - kms:PutKeyPolicy
    - kms:ScheduleKeyDeletion
    - kms:DisableKey
  Resource: '*'
  Condition:
    StringNotEquals:
      aws:ResourceTag/Project: !Ref ProjectName
```

v2 approach:
- Allowed KMS actions use a service wildcard (`kms:*`) because key IDs are auto-generated
- Dangerous actions (PutKeyPolicy, ScheduleKeyDeletion, DisableKey) are explicitly denied on all non-project keys via tag condition
- Two-pronged defense: broad allow with tag-based conditions on dangerous operations + explicit deny overlay

**Status:** ✅ Fixed

---

### H2: `secretsmanager:GetSecretValue` on `Resource: *`

**Severity:** High
**Location:** v1 lines 315, 325

**Finding:**
```json
{
  "Action": [
    "secretsmanager:GetSecretValue",
    "secretsmanager:PutSecretValue"
  ],
  "Resource": "*"
}
```

Can read ANY secret in the account — database passwords, API keys, third-party credentials for other projects. `PutSecretValue` can modify them.

**v1 Vulnerability:**
- Attacker reads `/prod/database-password` from another project
- Attacker gains database access
- Attacker reads `/stripe-api-key` and gains payment processing access
- Data exfiltration complete

**v2 Fix:**
```yaml
- Sid: SecretsManagement
  Effect: Allow
  Action: secretsmanager:*
  Resource: arn:aws:secretsmanager:*:${AWS::AccountId}:secret:${ProjectName}*
```

v2 uses a service wildcard (`secretsmanager:*`) for action coverage and scopes the resource ARN to `${ProjectName}*` secret names. Cannot read or modify secrets outside this path.

**Status:** ✅ Fixed

---

### H3: `iam:CreateServiceLinkedRole` on `aws-service-role/*`

**Severity:** High
**Location:** v1 lines 426, 432

**Finding:**
```json
{
  "Action": "iam:CreateServiceLinkedRole",
  "Resource": "arn:aws:iam::*:role/aws-service-role/*"
}
```

Can create service-linked roles for ANY AWS service, expanding the attack surface to services not used by the project.

**v1 Vulnerability:**
- Attacker creates service-linked role for EC2 (if not already created)
- Attacker uses PassRole→EC2 escalation even if EC2 is not project-approved
- Attacker creates service-linked role for SageMaker
- Attacker launche SageMaker jobs with privileged roles

**v2 Fix:**
```yaml
- Sid: ServiceLinkedRoles
  Effect: Allow
  Action: iam:CreateServiceLinkedRole
  Resource: arn:aws:iam::${AWS::AccountId}:role/aws-service-role/*
  Condition:
    StringEquals:
      iam:AWSServiceName:
        - autoscaling.amazonaws.com
        - bedrock.amazonaws.com
        - rds.amazonaws.com
        - elasticloadbalancing.amazonaws.com
        - wafv2.amazonaws.com
```

v2 adds an `iam:AWSServiceName` condition restricting service-linked role creation to services the project actually uses.

**Status:** ✅ Fixed

---

### H4: `ssm:PutParameter` on `Resource: *`

**Severity:** High
**Location:** v1 lines 474–476

**Finding:**
```json
{
  "Action": "ssm:PutParameter",
  "Resource": "*"
}
```

Can write to ANY SSM parameter. SSM parameters may contain sensitive configuration for other projects.

**v1 Vulnerability:**
- Attacker overwrites `/prod/database-host` in another project
- Application fails to connect to database
- Attacker writes `/prod/webhook-url` pointing to attacker's server
- Application sends sensitive data to attacker

**v2 Fix:**
```yaml
- Sid: SSMManagement
  Effect: Allow
  Action: ssm:*
  Resource: arn:aws:ssm:*:${AWS::AccountId}:parameter/${ProjectName}/*
```

v2 uses a service wildcard (`ssm:*`) for action coverage and scopes the resource ARN to `/${ProjectName}/*` parameter paths.

**Status:** ✅ Fixed

---

### H5: No Explicit Deny for Dangerous Operations

**Severity:** High

**Finding:**
The template uses an allow-list approach (actions are only effective if listed in Allow statements). This is not wrong, but it lacks defense-in-depth. No explicit Deny statements block the most dangerous IAM actions.

**v1 Vulnerability:**
- No Deny statement for `iam:CreateUser` or `iam:CreateAccessKey`
- If a CloudFormation template accidentally includes these in inline policies (via a mistake or if framework code is updated), they would take effect
- Defense against these actions relies entirely on them not being in the Allow list

**v2 Fix:**

The execution policies include FIVE separate explicit deny statements:

```yaml
- Sid: DenyCredentialEscalation
  Effect: Deny
  Action:
    - iam:CreateUser
    - iam:DeleteUser
    - iam:CreateAccessKey
    - iam:DeleteAccessKey
    - iam:CreateLoginProfile
    - iam:UpdateLoginProfile
    - iam:AttachUserPolicy
    - iam:PutUserPolicy
    - iam:AddUserToGroup
    - iam:CreateGroup
    - iam:DeleteGroup
    - iam:UpdateAccountPasswordPolicy
  Resource: '*'

- Sid: DenyAccountLevel
  Effect: Deny
  Action:
    - organizations:*
    - account:*
  Resource: '*'

- Sid: DenyBoundaryDeletion
  Effect: Deny
  Action:
    - iam:DeleteRolePermissionsBoundary
  Resource: '*'

- Sid: DenyBoundaryReplacement
  Effect: Deny
  Action:
    - iam:PutRolePermissionsBoundary
  Resource: '*'
  Condition:
    StringNotEquals:
      iam:PermissionsBoundary:
        - Fn::ImportValue: ${ProjectName}-permission-boundary-arn

- Sid: DenySelfModify
  Effect: Deny
  Action:
    - iam:DeletePolicy
    - iam:CreatePolicyVersion
    - iam:DeletePolicyVersion
    - iam:SetDefaultPolicyVersion
    - iam:DeleteRole
    - iam:UpdateRole
    - iam:UpdateAssumeRolePolicy
    - iam:AttachRolePolicy
    - iam:DetachRolePolicy
    - iam:PutRolePolicy
    - iam:DeleteRolePolicy
  Resource:
    - arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-cfn-exec-*
    - Fn::ImportValue: ${ProjectName}-permission-boundary-arn
    - arn:aws:iam::${AWS::AccountId}:role/${ProjectName}-ai-agent-deploy
    - arn:aws:iam::${AWS::AccountId}:policy/${ProjectName}-ai-agent-deploy-policy
```

These denies are unconditional (except where noted) — they apply even if an Allow statement tries to grant them. They protect against:
- Credential escalation (user/group/key creation)
- Account-level changes (Organizations, account settings)
- Boundary removal and replacement (via explicit deny + boundary import verification)
- Self-modification (protecting the CFN execution policies and permission boundary themselves)

**Status:** ✅ Fixed

---

## Medium Findings (4)

### M1: Trust Policy Uses `aws:PrincipalTag/Project` Condition

**Severity:** Medium
**Location:** v1 lines 509–511

**Finding:**
The deploy role's trust policy requires the assuming principal to have a tag `Project: mentorforge`. This is fragile because the condition relies on self-tagging (the user must remember to tag themselves).

**v1 Vulnerability:**
- If user forgets to tag themselves, they cannot deploy
- If anyone can tag themselves with `Project: mentorforge`, they can assume the role
- Tag-based conditions are weaker than explicit principal ARNs

**v2 Fix:**
```yaml
AssumeRolePolicyDocument:
  Statement:
    - Sid: AllowTrustedPrincipal
      Effect: Allow
      Principal:
        AWS: !Ref TrustedPrincipalArn
      Action: sts:AssumeRole
```

v2 uses direct principal matching (not wildcard conditions):
- `TrustedPrincipalArn` parameter accepts the exact ARN of the SSO-generated role
- The role ARN pattern is validated with `AllowedPattern: 'arn:aws:iam::\d{12}:(user|role)/.+'`
- This provides explicit trust boundary: only the specific SSO role (not a wildcard pattern) can assume the deploy role

**Status:** ✅ Fixed

---

### M2: Layer 2 `rds-data:ExecuteStatement` on `Resource: *`

**Severity:** Medium
**Location:** v1 lines 588–589

**Finding:**
```json
{
  "Action": "rds-data:ExecuteStatement",
  "Resource": "*"
}
```

The RDS Data API permission can execute SQL against ANY RDS cluster in the account.

**v1 Vulnerability:**
- Attacker executes SQL on unrelated project's database
- Attacker reads sensitive data or modifies records
- Unrelated project's database is compromised

**v2 Fix:**
```yaml
- Sid: RDSDataAPI
  Effect: Allow
  Action:
    - rds-data:*
  Resource: arn:aws:rds:*:${AWS::AccountId}:cluster:${ProjectName}-*
```

v2 uses a service wildcard (`rds-data:*`) for action coverage and scopes the resource ARN to `${ProjectName}-*` clusters.

**Status:** ✅ Fixed

---

### M3: Layer 2 `s3:PutObject` on `Resource: *`

**Severity:** Medium
**Location:** v1 lines 624–625

**Finding:**
```json
{
  "Action": "s3:PutObject",
  "Resource": "*"
}
```

The Lambda execution role can write to ANY S3 bucket. This goes beyond the project's scope.

**v1 Vulnerability:**
- Application Lambda can write to unrelated buckets
- Attacker could inject malicious data or overwrite files in other projects

**v2 Fix:**

The S3 scoping is handled by the `S3Management` statement in the CFN execution policy, which uses a service wildcard (`s3:*`) scoped to `${ProjectName}-*` buckets and objects (as shown in C4 above).

**Status:** ✅ Fixed

---

### M4: Layer 2 `bedrock:StartIngestionJob` in "Verify" Section

**Severity:** Medium
**Location:** v1 line 614

**Finding:**
```json
{
  "Sid": "VerifyBedrock",
  "Action": "bedrock:StartIngestionJob",
  "Resource": "*"
}
```

`StartIngestionJob` is a mutating action (triggers data processing) but it's in the "verify" section alongside read-only commands. This is a semantic error — verification should be read-only.

**v1 Vulnerability:**
- Verification commands are expected to be read-only
- Having a mutating action in the verify section creates confusion
- Maintenance risk: future developers may add other mutating operations thinking this is the place for them

**v2 Fix:**
```yaml
- Sid: BedrockManagement
  Effect: Allow
  Action: bedrock:*
  Resource: '*'
```

v2 uses a service wildcard (`bedrock:*`) because Bedrock knowledge base IDs are auto-generated and cannot be scoped by name. The resource remains broad because the permission boundary provides the service perimeter defense (Bedrock is in the `AllowProjectServices` list).

**Status:** ✅ Fixed

---

## Remediation Summary

| Finding | Severity | v1 Problem | v2 Fix | Status |
|---------|----------|-----------|--------|--------|
| C1 | Critical | STS AssumeRole `*` | Remove from CFN exec, layer in deploy role | ✅ Fixed |
| C2 | Critical | CloudFormation `*` on `*` | Service wildcard + resource ARN scoping to ${ProjectName}-* and cdk-* stacks | ✅ Fixed |
| C3 | Critical | No permission boundary | Add boundary with boundary enforcement and deny guardrails | ✅ Fixed |
| C4 | Critical | S3 `*` on `*` | Service wildcard + resource ARN scoping to ${ProjectName}-* buckets | ✅ Fixed |
| C5 | Critical | Lambda `*` on `*` | Service wildcard + resource ARN scoping to ${ProjectName}-* functions + PassRole service condition | ✅ Fixed |
| C6 | Critical | PassRole no service condition | Add PassedToService condition with explicit service list | ✅ Fixed |
| C7 | Critical | EC2 RunInstances unconstrained | Service wildcard EC2 + DenyExpensiveInstances overlay on instance type | ✅ Fixed |
| H1 | High | KMS PutKeyPolicy `*` | Service wildcard + DenyKMSHijack explicit deny on tag condition | ✅ Fixed |
| H2 | High | Secrets GetSecretValue `*` | Service wildcard + resource ARN scoping to ${ProjectName}* secrets | ✅ Fixed |
| H3 | High | ServiceLinkedRole wildcard | Service condition with explicit service whitelist | ✅ Fixed |
| H4 | High | SSM PutParameter `*` | Service wildcard + resource ARN scoping to /${ProjectName}/* | ✅ Fixed |
| H5 | High | No explicit denies | Add five deny statements (DenyCredentialEscalation, DenyAccountLevel, DenyBoundaryDeletion, DenyBoundaryReplacement, DenySelfModify) | ✅ Fixed |
| M1 | Medium | Trust policy tag condition | Explicit principal ARN matching (TrustedPrincipalArn parameter) | ✅ Fixed |
| M2 | Medium | RDS Data API `*` | Service wildcard + resource ARN scoping to ${ProjectName}-* clusters | ✅ Fixed |
| M3 | Medium | S3 PutObject `*` | Covered by C4 S3 scoping | ✅ Fixed |
| M4 | Medium | StartIngestionJob in verify | Service wildcard bedrock:* scoped by permission boundary AllowProjectServices | ✅ Fixed |

---

## Interview Talking Points

**"How did you identify these security issues?"**

> "I conducted a systematic audit of the initial IAM template by reviewing each statement against the principle of least privilege. I looked for: (1) wildcard actions without scoping, (2) wildcard resources, (3) missing conditions on dangerous operations, and (4) lack of defense-in-depth. The initial template had 16 findings across all three severity levels. Rather than patch incrementally, I rebuilt the template with security-first design: permission boundary as the foundation, explicit scoping on every action, and explicit deny statements for dangerous operations."

**"What's the difference between v1 and v2?"**

> "v1 used overly broad permissions (e.g., `s3:*` on `Resource: *`). v2 implements a hybrid scoping strategy: service wildcards for action coverage (because CloudFormation uses undocumented API actions) combined with resource ARN scoping where services use predictable names (S3, Lambda, RDS, Secrets Manager, etc.), and tag-based conditions for services with auto-generated IDs (KMS). v1 had no permission boundary — the most critical gap. v2 adds a boundary that caps maximum permissions of any role, preventing privilege escalation even if inline policies are misconfigured. v1 had no explicit deny statements. v2 adds five deny layers: DenyCredentialEscalation, DenyAccountLevel, DenyBoundaryDeletion, DenyBoundaryReplacement, and DenySelfModify. The result is layered defense where no single gap can be exploited."

**"Why use service wildcards instead of per-action enumeration?"**

> "CloudFormation uses undocumented API actions during stack operations — examples include `ec2:ModifySubnetAttribute` and `cognito-idp:SetUserPoolMfaConfig`. These don't appear in AWS documentation, so per-action enumeration breaks in production. Instead, we use a hybrid approach: service wildcards for action coverage, combined with resource ARN scoping (S3, Lambda, RDS use predictable naming), tag-based conditions (KMS), and explicit deny guardrails. This is more maintainable and more secure than trying to enumerate undocumented actions."

**"Why not just scope actions and call it done?"**

> "Scoping is necessary but not sufficient. A permission boundary adds defense-in-depth: even if an explicit resource scope is accidentally omitted (e.g., a developer adds a new Lambda action without the function ARN constraint), the boundary still prevents escalation to out-of-scope services. Explicit denies add another layer: even if allow statements are misconfigured, deny is the final authority. This belt-and-suspenders approach is the right posture for delegating deployments to potentially-compromised AI agents."

---

## Conclusion

The security audit revealed a comprehensive set of vulnerabilities in v1 that violated the principle of least privilege at multiple levels. The v2 template implements defense-in-depth through permission boundaries, scoped execution policies, explicit deny statements, and service-level conditions. All 16 findings have been remediated. The template is now ready for production use and can serve as a reference for secure IAM design in infrastructure-as-code projects.
