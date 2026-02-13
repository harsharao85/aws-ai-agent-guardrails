# Four-Layer Defense Architecture for AI Agent Deployments

## Overview

This document describes a production-grade IAM architecture designed to safely delegate AWS infrastructure deployments to AI agents. The architecture uses four independent layers of defense, each preventing a different class of attacks. Layers are composable: an attacker must breach all four to gain meaningful privileges.

## The Problem: Delegating AWS Permissions to AI Agents

AI agents (whether Claude Code, ChatGPT plugins, or custom agents) require AWS permissions to deploy infrastructure. The naive approach — granting broad IAM permissions directly — creates an unacceptable security surface:

- **Privilege escalation**: An agent could create a new IAM role with AdministratorAccess and assume it.
- **Lateral movement**: An agent with Lambda permissions could create a function with a high-privilege role and invoke it.
- **Blast radius expansion**: An agent could modify unrelated resources or create long-lived credentials.
- **Self-modification**: An agent could remove its own restrictions or create backdoor roles.

Traditional role-based access control (RBAC) cannot prevent these attacks because they exploit legitimate IAM operations (CreateRole, PassRole, etc.). We need defense-in-depth: multiple layers that independently block escalation paths.

## Layer 1: Identity (IAM Identity Center / SSO)

**Purpose**: Ensure deployment credentials are temporary and tied to a human identity.

**Implementation**: Replace long-lived IAM access keys with IAM Identity Center (AWS SSO) temporary credentials. All deployments authenticate through a browser-based login flow enforced at the identity provider level.

**How it works**:
```
Developer runs: aws sso login --profile deploy
  → Browser opens Identity Center login screen
  → User authenticates with MFA
  → Identity Center issues temporary security token (auto-expires in 1-12 hours)
  → Token cached locally in ~/.aws/sso/cache/ (not ~/.aws/credentials)
  → Token auto-refreshes on next AWS API call
  → CloudTrail logs show actual user identity (e.g., "alice@company.com")
```

**Why this matters**:
- **Revocation is instant**: Disable SSO assignment → user cannot deploy within minutes
- **Audit trail is clear**: CloudTrail shows `alice@company.com` made the deployment, not an anonymous access key
- **Credential lifetime is bounded**: Even if compromised, credentials auto-expire in hours
- **MFA is enforced centrally**: Identity provider enforces MFA for all services, not per-role

**Attack vectors prevented**:
- Agent cannot create long-lived access keys (it has no access to do so)
- Agent cannot create an IAM user (Layer 3 blocks this)
- Compromised credentials cannot be used after session expiration
- CloudTrail provides an audit trail connecting deployments to human identities

**Layer 1 is necessary but insufficient**: Even with temporary credentials, an agent with broad IAM permissions could escalate to admin. Layer 2 adds a hard cap on those permissions.

## Layer 2: Permission Boundary (Service Envelope + Deny Guardrails)

**Purpose**: Create a hard ceiling on what any role can do, even if that role's inline policies grant broad permissions.

**Implementation**: Define a permission boundary policy that caps the effective permissions of all CloudFormation execution roles. Combine with explicit deny statements blocking dangerous operations.

**How it works**:

A permission boundary is a managed policy attached to a role that limits the role's maximum permissions. Even if you attach AdministratorAccess to a role, the boundary acts as a veto: the role's effective permissions are the intersection of its attached policies AND the boundary.

```
Role's attached policies: [Lambda:*, S3:*, IAM:*]
Permission boundary:      [Lambda:*, S3:*]
                          ↓
Effective permissions:    [Lambda:*, S3:*]  (IAM:* vetoed)
```

**The boundary policy for cloud infrastructure deployments**:

The permission boundary uses a **hybrid approach**: service-level wildcards for action coverage, paired with deny guardrails that block dangerous operations.

```yaml
Sid: AllowProjectServices
Effect: Allow
Action:
  - ec2:*
  - autoscaling:*
  - rds:*
  - rds-data:*
  - lambda:*
  - apigateway:*
  - cloudformation:*
  - cloudfront:*
  - s3:*
  - kms:*
  - secretsmanager:*
  - cognito-idp:*
  - bedrock:*
  - logs:*
  - cloudwatch:*
  - xray:*
  - events:*
  - sns:*
  - ssm:*
  - wafv2:*
  - tag:*
Resource: '*'

# Enumerated IAM actions (NOT iam:*)
Sid: AllowIAMManagement
Effect: Allow
Action:
  - iam:CreateRole
  - iam:DeleteRole
  - iam:GetRole
  - iam:UpdateRole
  - iam:UpdateAssumeRolePolicy
  - iam:AttachRolePolicy
  - iam:DetachRolePolicy
  - iam:PutRolePolicy
  - iam:DeleteRolePolicy
  - iam:GetRolePolicy
  - iam:ListRolePolicies
  - iam:ListAttachedRolePolicies
  - iam:TagRole
  - iam:UntagRole
  - iam:ListRoleTags
  - iam:PassRole
  - iam:PutRolePermissionsBoundary
  - iam:CreatePolicy
  - iam:DeletePolicy
  - iam:GetPolicy
  - iam:GetPolicyVersion
  - iam:CreatePolicyVersion
  - iam:DeletePolicyVersion
  - iam:ListPolicyVersions
  - iam:TagPolicy
  - iam:UntagPolicy
  - iam:CreateInstanceProfile
  - iam:DeleteInstanceProfile
  - iam:GetInstanceProfile
  - iam:AddRoleToInstanceProfile
  - iam:RemoveRoleFromInstanceProfile
  - iam:CreateServiceLinkedRole
  - iam:ListRoles
  - iam:ListPolicies
Resource: '*'

# Deny guardrails
Sid: DenyCredentialEscalation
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

Sid: DenyAccountLevel
Effect: Deny
Action:
  - organizations:*
  - account:*
Resource: '*'

Sid: DenyBoundaryRemoval
Effect: Deny
Action:
  - iam:DeleteRolePermissionsBoundary
Resource: '*'

Sid: DenyAssumeRole
Effect: Deny
Action:
  - sts:AssumeRole
Resource: '*'
```

**Why this matters**:
- **Privilege escalation is structurally impossible**: Even if CloudFormation creates a role with broad inline policies, the boundary prevents that role from assuming other roles, creating users, or bypassing the boundary itself.
- **Defense-in-depth through layers**: Boundary blocks escalation paths that explicit denies might miss.
- **Scope isolation**: All roles created by CloudFormation inherit the boundary, so you don't have to trust each role individually.

**Attack vectors prevented**:
- Agent cannot create an admin role (boundary blocks IAM privileges beyond the envelope)
- Agent cannot attach AdministratorAccess to a created role (boundary is the veto)
- Agent cannot remove its own boundary (explicit deny)
- Agent cannot escalate via `iam:PassRole` (Lambda/EC2 execution roles are capped by boundary)

**Layer 2 is necessary but insufficient**: A permission boundary defines what's allowed, but it doesn't prevent an agent from abusing those allowances. For example, if the boundary allows `s3:*` on any bucket, the agent can read data from unrelated projects. Layer 3 narrows the blast radius.

## Layer 3: Execution Policies (CFN Execution — Hybrid Action/Resource Scoping)

**Purpose**: Restrict infrastructure deployments to project-prefixed resources and block self-modification.

**Implementation**: Five scoped managed policies attached to the CDK bootstrap CFN execution role. The hybrid approach uses service-level wildcards (for undocumented CloudFormation actions) with deny guardrails that prevent tampering with the policies themselves or bypassing the permission boundary.

**Why five policies instead of one?**

A monolithic policy is harder to reason about and audit. Splitting into five service groups allows:
1. **Cognitive separation**: Easier to review security implications per domain (e.g., "what can compute do?")
2. **Principle of least privilege**: A Lambda function's execution role never touches VPC policies; a VPC role never touches Bedrock
3. **Reduced blast radius**: If one policy has a bug, damage is scoped to one service group
4. **AWS managed policy limits**: Managed policies have a 6,144-character limit; splitting avoids hitting that ceiling

**The five policies**:

### CFN Exec Policy A: Security (Deny Guardrails + IAM)

This policy enforces security guardrails that override allows from other policies. It denies dangerous IAM operations and prevents self-modification.

```yaml
# D1: Block credential escalation
Sid: DenyCredentialEscalation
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

# D2: Block account/org-level changes
Sid: DenyAccountLevel
Effect: Deny
Action:
  - organizations:*
  - account:*
Resource: '*'

Sid: DenySelfModify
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
  - 'arn:aws:iam::ACCOUNT_ID:policy/${ProjectName}-cfn-exec-*'
  - Fn::ImportValue: '${ProjectName}-permission-boundary-arn'
  - 'arn:aws:iam::ACCOUNT_ID:role/${ProjectName}-ai-agent-deploy'
  - 'arn:aws:iam::ACCOUNT_ID:policy/${ProjectName}-ai-agent-deploy-policy'

Sid: CreateRoleWithBoundary
Effect: Allow
Action:
  - iam:CreateRole
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:role/${ProjectName}-*'
Condition:
  StringEquals:
    iam:PermissionsBoundary: 'arn:aws:iam::ACCOUNT_ID:policy/${ProjectName}-permission-boundary'

Sid: ManageRoles
Effect: Allow
Action:
  - iam:DeleteRole
  - iam:GetRole
  - iam:UpdateRole
  - iam:UpdateAssumeRolePolicy
  - iam:AttachRolePolicy
  - iam:DetachRolePolicy
  - iam:PutRolePolicy
  - iam:DeleteRolePolicy
  - iam:GetRolePolicy
  - iam:ListRolePolicies
  - iam:ListAttachedRolePolicies
  - iam:TagRole
  - iam:UntagRole
  - iam:ListRoleTags
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:role/${ProjectName}-*'

Sid: PassRole
Effect: Allow
Action: iam:PassRole
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:role/${ProjectName}-*'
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

Sid: ServiceLinkedRoles
Effect: Allow
Action: iam:CreateServiceLinkedRole
Resource: 'arn:aws:iam::ACCOUNT_ID:role/aws-service-role/*'
Condition:
  StringEquals:
    iam:AWSServiceName:
      - autoscaling.amazonaws.com
      - bedrock.amazonaws.com
      - rds.amazonaws.com
      - elasticloadbalancing.amazonaws.com
      - wafv2.amazonaws.com

Sid: ManagePolicies
Effect: Allow
Action:
  - iam:CreatePolicy
  - iam:DeletePolicy
  - iam:GetPolicy
  - iam:GetPolicyVersion
  - iam:CreatePolicyVersion
  - iam:DeletePolicyVersion
  - iam:ListPolicyVersions
  - iam:TagPolicy
  - iam:UntagPolicy
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:policy/${ProjectName}-*'

Sid: InstanceProfiles
Effect: Allow
Action:
  - iam:CreateInstanceProfile
  - iam:DeleteInstanceProfile
  - iam:GetInstanceProfile
  - iam:AddRoleToInstanceProfile
  - iam:RemoveRoleFromInstanceProfile
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:instance-profile/${ProjectName}-*'

Sid: IAMRead
Effect: Allow
Action:
  - iam:ListRoles
  - iam:ListPolicies
  - iam:GetRole
  - iam:GetPolicy
Resource: '*'

# D3a: Unconditional deny on boundary deletion
# (condition key iam:PermissionsBoundary is absent for delete operations)
Sid: DenyBoundaryDeletion
Effect: Deny
Action: iam:DeleteRolePermissionsBoundary
Resource: '*'

# D3b: Conditional deny on boundary replacement
# Allows PutRolePermissionsBoundary ONLY when setting the project boundary
Sid: DenyBoundaryReplacement
Effect: Deny
Action: iam:PutRolePermissionsBoundary
Resource: '*'
Condition:
  StringNotEquals:
    iam:PermissionsBoundary:
      - Fn::ImportValue: '${ProjectName}-permission-boundary-arn'
```

**Enforcement**:
- `DenyCredentialEscalation` blocks user creation, access key creation (no backdoor users)
- `DenyAccountLevel` blocks organization and account-level changes (no blast radius expansion)
- `DenySelfModify` blocks modification of CFN execution policies, boundary, and deploy role
- `DenyBoundaryDeletion` unconditionally prevents boundary removal (defense-in-depth with Layer 2)
- `DenyBoundaryReplacement` prevents swapping the boundary for a weaker one
- IAM role creation allowed ONLY if permission boundary is attached (`CreateRoleWithBoundary`)
- `iam:PassRole` scoped to specific AWS services (Lambda, RDS, Bedrock, etc.) — no cross-service abuse

### CFN Exec Policy B: Infrastructure (VPC, RDS, Cognito)

Uses service-level wildcards for EC2, RDS, and Cognito to allow CloudFormation's internal undocumented actions (e.g., `ec2:ModifySubnetAttribute`, `cognito-idp:SetUserPoolMfaConfig`).

```yaml
Sid: Infrastructure
Effect: Allow
Action:
  - ec2:*
  - autoscaling:*
  - rds:*
  - rds-data:*
  - cognito-idp:*
Resource: '*'
```

**Enforcement**:
- Service-level wildcards match the permission boundary's service-envelope strategy
- No per-action enumeration (CloudFormation uses internal actions not documented in IAM docs)
- Defense-in-depth via permission boundary (Layer 2) caps what's actually allowed
- Per-Lambda IAM policies (Layer 3 at runtime) add additional scoping

### CFN Exec Policy C: Compute & Platform

Covers Lambda, API Gateway, CloudFormation, and parameter store with service-level wildcards.

```yaml
Sid: ComputePlatform
Effect: Allow
Action:
  - lambda:*
  - apigateway:*
  - cloudformation:*
  - ssm:*
Resource: '*'

Sid: STS
Effect: Allow
Action: sts:GetCallerIdentity
Resource: '*'
```

**Enforcement**:
- Service-level wildcards for CloudFormation (uses internal CreateStack, UpdateStack, etc.)
- Lambda creation and management via CloudFormation
- SSM for parameter store and secrets integration
- `sts:GetCallerIdentity` for deployment verification

### CFN Exec Policy D: Storage & Encryption

Covers S3, CloudFront, KMS, and Secrets Manager with service-level wildcards and a deny guardrail.

```yaml
Sid: StorageEncryption
Effect: Allow
Action:
  - s3:*
  - cloudfront:*
  - kms:*
  - secretsmanager:*
Resource: '*'

Sid: DenyKMSHijack
Effect: Deny
Action:
  - kms:PutKeyPolicy
  - kms:ScheduleKeyDeletion
  - kms:DisableKey
Resource: '*'
Condition:
  StringNotEquals:
    aws:ResourceTag/Project: '${ProjectName}'
```

**Enforcement**:
- `s3:*` on Resource: '*' for CloudFormation's bucket creation and configuration
- `kms:*` on Resource: '*' for key operations
- `DenyKMSHijack` explicitly blocks modification of KMS keys outside this project (by tag)
- Even with `kms:*` allow above, the deny overrides for non-project resources

### CFN Exec Policy E: AI & Observability

Covers Bedrock, CloudWatch Logs, WAF, EventBridge, and SNS with service-level wildcards.

```yaml
Sid: AIObservability
Effect: Allow
Action:
  - bedrock:*
  - logs:*
  - cloudwatch:*
  - xray:*
  - wafv2:*
  - events:*
  - sns:*
Resource: '*'
```

**Enforcement**:
- `bedrock:*` for knowledge base creation, data source management, and ingestion
- `logs:*` for CloudWatch log group creation and retention
- `wafv2:*` for Web Application Firewall rules (prod deployments)
- `events:*` for EventBridge rules
- `sns:*` for SNS topics

**Why this hybrid approach works**:

1. **Service wildcards ensure CloudFormation compatibility**: CloudFormation uses internal actions not in the public IAM docs (e.g., `ec2:ModifySubnetAttribute`). Per-action enumeration causes deploy failures. Service wildcards solve this.
2. **Resource ARN scoping in Layer 3 (runtime)**: Per-Lambda IAM policies add resource-level scoping after deployment. Lambda functions for chat handlers, admin APIs, etc. have their own policies scoped to specific Bedrock KBs, S3 buckets, and RDS clusters.
3. **Deny guardrails prevent abuse**: `DenyBoundaryDeletion`, `DenyBoundaryReplacement`, `DenySelfModify`, and `DenyKMSHijack` block dangerous operations regardless of the allows above.
4. **Permission boundary caps the service envelope**: Layer 2's boundary prevents escalation across service boundaries.
5. **Tag-based conditions protect shared resources**: KMS keys outside the project are protected via tags even though the policy allows `kms:*`.

**Why this is better than per-action policies**:

- ✓ CloudFormation doesn't fail on undocumented actions
- ✓ Fewer maintenance headaches (no adding actions every time AWS releases a new one)
- ✓ Still defense-in-depth (boundary + deny guardrails + runtime policies)
- ✗ Trusts service-level scoping instead of action-level enumeration

**Attack vectors prevented**:
- Agent cannot create IAM users or access keys (Deny guardrails in Policy A)
- Agent cannot modify KMS keys outside the project (DenyKMSHijack)
- Agent cannot modify the CFN execution policies themselves (DenySelfModify)
- Agent cannot remove the permission boundary (DenyBoundaryDeletion + DenyBoundaryReplacement)

**Layer 3 is necessary but insufficient**: Even with scoped permissions and deny guardrails, an agent could create a function and invoke it directly if it had `InvokeFunction` on the CFN execution role. Layer 4 prevents direct resource invocation.

## Layer 4: Deploy Role (CDK Orchestration + Scoped Verification + Data Operations)

**Purpose**: Prevent the deployment agent from invoking or modifying resources directly. The deploy role orchestrates CloudFormation but has explicit bounds on what it can do directly.

**Implementation**: The deploy role that the agent directly uses has three categories of permissions:

1. **CDK Orchestration**: Assume CDK bootstrap roles
2. **Infrastructure Verification**: Read-only describe/list operations across deployed services
3. **Project-Scoped Data Operations**: RDS Data API, Lambda invocation, Bedrock model invocation, S3 read/write on project-prefixed buckets, Secrets Manager read for database credentials

**The deploy role policy**:

```yaml
Sid: AssumeCDKRoles
Effect: Allow
Action: sts:AssumeRole
Resource:
  - 'arn:aws:iam::ACCOUNT_ID:role/cdk-${CDKQualifier}-deploy-role-${ACCOUNT_ID}-${REGION}'
  - 'arn:aws:iam::ACCOUNT_ID:role/cdk-${CDKQualifier}-file-publishing-role-${ACCOUNT_ID}-${REGION}'
  - 'arn:aws:iam::ACCOUNT_ID:role/cdk-${CDKQualifier}-image-publishing-role-${ACCOUNT_ID}-${REGION}'
  - 'arn:aws:iam::ACCOUNT_ID:role/cdk-${CDKQualifier}-lookup-role-${ACCOUNT_ID}-${REGION}'

Sid: CDKBucket
Effect: Allow
Action:
  - s3:GetObject
  - s3:PutObject
  - s3:DeleteObject
  - s3:GetBucketLocation
  - s3:ListBucket
Resource:
  - 'arn:aws:s3:::cdk-${CDKQualifier}-assets-${ACCOUNT_ID}-${REGION}'
  - 'arn:aws:s3:::cdk-${CDKQualifier}-assets-${ACCOUNT_ID}-${REGION}/*'

Sid: CFNRead
Effect: Allow
Action:
  - cloudformation:DescribeStacks
  - cloudformation:DescribeStackEvents
  - cloudformation:DescribeStackResources
  - cloudformation:GetTemplate
  - cloudformation:ListStacks
Resource: '*'

Sid: VerifyInfra
Effect: Allow
Action:
  - ec2:DescribeVpcs
  - ec2:DescribeSubnets
  - ec2:DescribeSecurityGroups
  - ec2:DescribeNatGateways
  - ec2:DescribeVpcEndpoints
  - ec2:DescribeRouteTables
  - ec2:DescribeInstances
  - ec2:DescribeFlowLogs
  - rds:DescribeDBClusters
  - rds:DescribeDBInstances
  - rds:DescribeDBSubnetGroups
  - rds:ListTagsForResource
  - cognito-idp:DescribeUserPool
  - cognito-idp:DescribeUserPoolClient
  - cognito-idp:ListUserPools
  - cognito-idp:ListUserPoolClients
Resource: '*'

Sid: DataAPI
Effect: Allow
Action:
  - rds-data:ExecuteStatement
  - rds-data:BatchExecuteStatement
Resource: 'arn:aws:rds:${REGION}:${ACCOUNT_ID}:cluster:${ProjectName}-*'

Sid: VerifyAI
Effect: Allow
Action:
  - bedrock:ListFoundationModels
  - bedrock:GetFoundationModel
  - bedrock:GetKnowledgeBase
  - bedrock:ListKnowledgeBases
  - bedrock:GetDataSource
  - bedrock:ListDataSources
  - bedrock:GetIngestionJob
  - bedrock:ListIngestionJobs
  - bedrock:InvokeModel
  - bedrock:InvokeModelWithResponseStream
  - bedrock:Retrieve
  - bedrock:RetrieveAndGenerate
  - bedrock:StartIngestionJob
Resource: '*'

Sid: VerifyStorageOps
Effect: Allow
Action:
  - s3:ListAllMyBuckets
  - s3:ListBucket
  - s3:GetBucketLocation
  - s3:GetObject
Resource: '*'

Sid: S3WriteProject
Effect: Allow
Action: s3:PutObject
Resource: 'arn:aws:s3:::${ProjectName}-*/*'

Sid: VerifyOps
Effect: Allow
Action:
  - cloudwatch:DescribeAlarms
  - cloudwatch:GetDashboard
  - cloudwatch:ListDashboards
  - logs:DescribeLogGroups
  - xray:GetServiceGraph
  - secretsmanager:ListSecrets
  - secretsmanager:DescribeSecret
Resource: '*'

Sid: SecretsManagerRead
Effect: Allow
Action:
  - secretsmanager:GetSecretValue
Resource:
  - 'arn:aws:secretsmanager:${REGION}:${ACCOUNT_ID}:secret:${ProjectName}/*'
  - 'arn:aws:secretsmanager:${REGION}:${ACCOUNT_ID}:secret:${ProjectName}/*'
Condition:
  StringEquals:
    'aws:ResourceAccount': '${ACCOUNT_ID}'

Sid: Identity
Effect: Allow
Action: sts:GetCallerIdentity
Resource: '*'

Sid: CostExplorer
Effect: Allow
Action: ce:GetCostAndUsage
Resource: '*'

Sid: LambdaOps
Effect: Allow
Action:
  - lambda:InvokeFunction
  - lambda:GetFunction
  - lambda:ListFunctions
Resource:
  - 'arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:${ProjectName}-*'
  - 'arn:aws:lambda:${REGION}:${ACCOUNT_ID}:function:${ProjectName}-*'
```

**How it works**:

```
Agent invokes: cdk deploy
  ↓
CDK needs to create Lambda → CloudFormation:CreateStack
  ↓
Deploy role assumes CDK bootstrap CFN exec role
  ↓
CFN exec role attaches scoped execution policies (A, B, C, D, E)
  ↓
CloudFormation creates Lambda with permission boundary attached
  ↓
CloudFormation creates per-function IAM policy scoped to project resources
  ↓
Result: Infrastructure created with every constraint applied
```

**Why this matters**:
- **Agent can invoke resources directly BUT only project-scoped ones**: `lambda:InvokeFunction` is allowed but scoped to `${ProjectName}-*` functions only. Cannot invoke functions from other projects.
- **Agent can execute RDS Data API statements BUT only on project clusters**: `rds-data:ExecuteStatement` is allowed but scoped to `${ProjectName}-*` clusters. Cannot modify other databases.
- **Agent can invoke Bedrock models**: Can call `bedrock:InvokeModel` and related actions for testing deployed knowledge bases.
- **Agent cannot assume arbitrary roles**: Only CDK bootstrap roles (which are created by CDK bootstrap with scoped policies).
- **Deployment is orchestration + verification**: The agent orchestrates CloudFormation (via bootstrap role assumption) and can verify deployments with read-only commands.
- **Session duration is bounded**: The agent's assumed session is limited to 1 hour max (due to role chaining from temporary credentials).

**Attack vectors prevented**:
- Agent cannot invoke a Lambda from a different project (resource scoping blocks this)
- Agent cannot modify an RDS cluster from a different project (resource scoping blocks this)
- Agent cannot assume an admin role (only bootstrap roles allowed)
- Agent cannot create long-running sessions (1-hour limit via role chaining)

**The complete chain**:

```
┌─────────────────────────────────────────────────────────────┐
│ Layer 1: SSO (IAM Identity Center)                          │
│ • Temporary credentials (auto-expire)                       │
│ • Browser MFA enforced                                      │
│ • Clear audit trail (human identity in CloudTrail)         │
└─────────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────────┐
│ Layer 2: Permission Boundary (Service Envelope + Denies)   │
│ • Hard ceiling on role permissions                         │
│ • Explicit deny blocks credential escalation paths         │
│ • Explicit deny blocks IAM user/key creation               │
│ • Explicit deny blocks boundary removal                    │
│ • Explicit deny blocks cross-account lateral movement      │
└─────────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────────┐
│ Layer 3: Execution Policies (5 scoped policy groups)       │
│ • Security: Deny guardrails + IAM with boundary condition  │
│ • Infra: VPC/RDS/Cognito with service-level wildcards      │
│ • Compute: Lambda/API GW with service-level wildcards      │
│ • Storage: S3/KMS/Secrets with DenyKMSHijack guardrail    │
│ • AI/Ops: Bedrock/CloudWatch/WAF/Events/SNS wildcards      │
│ • All defend via permission boundary + deny guardrails     │
└─────────────────────────────────────────────────────────────┘
                          ↓
┌─────────────────────────────────────────────────────────────┐
│ Layer 4: Deploy Role (Orchestration + Scoped Data Ops)     │
│ • Assume CDK bootstrap roles (CloudFormation execution)    │
│ • Read-only infrastructure verification (describe/list)    │
│ • RDS Data API on project-prefixed clusters only           │
│ • Lambda invocation on project-prefixed functions only     │
│ • Bedrock model invocation (testing, not training)         │
│ • S3 read/write on project-prefixed buckets only           │
│ • Session duration: 1 hour max                             │
└─────────────────────────────────────────────────────────────┘
                          ↓
                   Resource Created
             (with all 4 layers enforced)
```

## Why All Four Layers Are Necessary

**Layer 1 alone** (SSO): Credential lifetime is bounded, but a 12-hour session is enough for an agent to escalate to admin with broad permissions.

**Layers 1-2** (SSO + Boundary): Permission boundary prevents escalation, but it still allows broad access within the boundary. Agent can read all project secrets, modify all project resources, and invoke any function it created.

**Layers 1-3** (SSO + Boundary + Scoped Policies): Scoped policies narrow blast radius and add deny guardrails, but they cover infrastructure deployment only. The CFN execution role (Layer 3) is powerful. If the agent could assume arbitrary roles or invoke arbitrary resources, it could abuse that power.

**Layers 1-4** (Full stack): Agent is reduced to an orchestrator with scoped data access. It can:
- Trigger CloudFormation operations via bootstrap role assumption (infrastructure deployment)
- Execute RDS Data API statements on project databases (testing, schema application)
- Invoke project Lambda functions (testing)
- Access project Bedrock models (testing)
- Access project S3 buckets (configuration, documents)

But it cannot:
- Escalate privileges (Layer 2)
- Access resources outside project scope (Layer 3 + 4)
- Assume roles outside the bootstrap set (Layer 4)
- Maintain long-lived access (Layer 1)

## Operational Consequences

This architecture comes with explicit trade-offs:

### What the agent CAN do:
- Deploy CDK stacks with ${ProjectName}-prefixed resources
- Create/update/delete resources via CloudFormation
- Execute RDS Data API statements on project databases (apply schemas, test migrations)
- Invoke project Lambda functions directly (test deployments, run ad-hoc tasks)
- Invoke Bedrock models (test knowledge base retrieval, RAG pipelines)
- Read/write to project S3 buckets (upload documents, export logs)
- Run read-only verification commands (describe/list infrastructure)
- Use temporary credentials with automatic expiration

### What the agent CANNOT do:
- Create IAM users or access keys
- Remove permission boundaries
- Access resources outside ${ProjectName} namespace
- Modify RDS clusters from other projects
- Create long-lived credentials
- Escalate to higher privilege levels
- Assume non-bootstrap IAM roles
- Modify the CFN execution policies themselves

### Operational burden:
- If deployment fails and needs a new AWS action:
  - If it's infrastructure deployment (CloudFormation): Add to one of the 5 execution policies and re-bootstrap
  - If it's data/runtime operations: Add to the deploy role's data operations section
  - If it's verification: Add to the deploy role's verify section
- To revoke access: Disable SSO assignment (instant)
- To extend session duration: Accept that deployments taking >1 hour should be rare and investigated
- Permission set recreation (rare): Stack must be redeployed with the new SSO role ARN

## Summary

The four-layer model is intentionally redundant. Each layer independently prevents a class of attacks, so an attacker must breach all four to cause harm. This is the appropriate security posture for delegating infrastructure deployments to AI agents — not because AI is inherently untrustworthy, but because any agent with broad AWS permissions is a large blast radius waiting to be exploited.

The hybrid approach in Layers 2-3 (service-level wildcards + deny guardrails + permission boundary) balances practical deployment needs (CloudFormation compatibility) with strong defense-in-depth (multiple independent controls). Layer 4's scoped data operations allow testing and verification without sacrificing the orchestration-only principle.
