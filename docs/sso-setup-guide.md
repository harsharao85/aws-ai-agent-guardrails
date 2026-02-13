# IAM Identity Center (SSO) Setup Guide

This guide walks you through replacing long-lived IAM access keys with IAM Identity Center temporary credentials. At the end, you'll have zero access keys on disk and zero long-lived credentials anywhere in your infrastructure deployment pipeline.

---

## Overview

**Before:** IAM user with access key stored in `~/.aws/credentials` (long-lived, one revocation vector)

**After:** IAM Identity Center SSO with temporary credentials cached in `~/.aws/sso/cache/` (auto-expire, single revocation point)

```
IAM Identity Center (Management Account)
  └─ SSO User: your-email@company.com
       └─ Permission Set: DeployAccess
            └─ Account Assignment: Member Account
                 └─ Cached temporary token in ~/.aws/sso/cache/
                      └─ Assumed role: deploy-role (scoped permissions)
```

---

## Prerequisites

- [ ] AWS Organizations with at least two accounts
  - **Management account:** Where IAM Identity Center is enabled
  - **Member account:** Where the infrastructure project lives
- [ ] Admin access to the management account (for Identity Center configuration)
- [ ] Admin access to the member account (for CloudFormation stack deployment)
- [ ] AWS CLI v2 installed (`aws --version` should show 2.x)
- [ ] Existing CloudFormation IAM setup template deployed in member account
- [ ] CDK bootstrapped in member account (`cdk bootstrap` run previously)

---

## Phase 1: IAM Identity Center Setup (Management Account Console)

### Step 1.1: Enable IAM Identity Center

If already enabled, skip to step 1.2.

1. Sign into the **management account** console as admin
2. Open **IAM Identity Center** (search in the AWS console)
3. Click **Enable IAM Identity Center** if prompted
4. Choose the region where Identity Center should be deployed (typically `us-east-1`)
5. Wait for activation (1-2 minutes)

**Record these values:**
- **SSO Start URL:** You'll see this in the Identity Center dashboard (format: `https://d-xxxxxxxx.awsapps.com/start`)
- **SSO Region:** The region you selected

### Step 1.2: Create an SSO User

1. In the Identity Center console, navigate to **Users**
2. Click **Add user**
3. Fill in the form:
   - **Username:** `claude_deploy_user` (or your preferred name)
   - **Email address:** Your email (required for initial password setup)
   - **First name / Last name:** Your name
4. Click **Add user**
5. Complete the email verification and password setup flow that Identity Center sends

**Record:**
- Your username (e.g., `claude_deploy_user`)

### Step 1.3: Create a Permission Set

A permission set is a template of permissions that can be assigned to users for specific accounts. We'll create a minimal permission set that can only assume the deploy role.

1. In the Identity Center console, navigate to **Permission sets**
2. Click **Create permission set**
3. Choose **Custom permission set**
4. Fill in the form:
   - **Name:** `DeployAccess`
   - **Description:** `Allows assumption of the deploy role for infrastructure deployments. Actual permissions are scoped in the deploy role.`
   - **Session duration:** `1 hour`
5. Expand **Inline policy**
6. Paste the following JSON:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "AssumeDeployRole",
      "Effect": "Allow",
      "Action": "sts:AssumeRole",
      "Resource": "arn:aws:iam::MEMBER_ACCOUNT_ID:role/deploy-role"
    }
  ]
}
```

Replace `MEMBER_ACCOUNT_ID` with your 12-digit member account ID (where the project lives).

7. Click **Create**

**Record:**
- Permission set name: `DeployAccess`

### Step 1.4: Assign Permission Set to Your User

1. In the Identity Center console, navigate to **AWS accounts**
2. Select your **member account** (the project account)
3. Click **Assign users or groups**
4. Select your SSO user (the one created in step 1.2)
5. Select the **DeployAccess** permission set
6. Click **Submit**

Identity Center creates a role in the member account. Wait 10-30 seconds for the assignment to propagate.

### Step 1.5: Get the SSO Role ARN

Identity Center automatically creates a role in the member account when you assign a permission set. You need to find this role ARN to update the CloudFormation template.

1. Sign into the **member account** console as admin
2. Navigate to **IAM → Roles**
3. Search for `AWSReservedSSO_DeployAccess`
4. Click the role to view its details
5. Copy the **ARN** (format: `arn:aws:iam::MEMBER_ACCOUNT_ID:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_DeployAccess_SUFFIX`)

**The ARN might include a region if Identity Center is in a region other than us-east-1:**
```
arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/us-west-2/AWSReservedSSO_DeployAccess_abc123def456
```

**Record this ARN exactly — you'll paste it in Phase 2.**

---

## Phase 2: Update CloudFormation IAM Stack

The IAM CloudFormation template needs to trust the SSO role created in Phase 1. You'll update the template's trust policy to include the exact SSO role ARN.

### Step 2.1: Prepare Command

From the member account terminal, using **admin credentials**, prepare the CloudFormation update command.

Replace the placeholders:
- `YOUR_EXACT_SSO_ROLE_ARN` with the ARN from step 1.5
- `MEMBER_ACCOUNT_ID` with your 12-digit account ID

```bash
# Step 1: Deploy base infrastructure (permission boundary + deploy role)
aws cloudformation deploy \
  --template-file cloudformation/base.yaml \
  --stack-name project-guardrails-base \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    ProjectName="myproject" \
    TrustedPrincipalArn="YOUR_EXACT_SSO_ROLE_ARN" \
  --region us-east-1

# Step 2: Deploy execution policies (5 scoped CFN execution policies)
aws cloudformation deploy \
  --template-file cloudformation/execution-policies.yaml \
  --stack-name project-guardrails-execution \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    ProjectName="myproject" \
  --region us-east-1
```

Example:
```bash
aws cloudformation deploy \
  --template-file cloudformation/base.yaml \
  --stack-name myproject-guardrails-base \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    ProjectName="myproject" \
    TrustedPrincipalArn="arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_DeployAccess_a1b2c3d4e5f6" \
  --region us-east-1
```

### Step 2.2: Execute Update

Run the command from step 2.1. CloudFormation updates the IAM stack with the SSO role in the trust policy.

```
Waiting for changeset to be created..
Waiting for stack create/update to complete
Successfully created/updated stack - project-iam-setup
```

### Step 2.3: Verify Trust Policy

Verify that the deploy role now trusts the SSO role:

```bash
aws iam get-role \
  --role-name deploy-role \
  --query 'Role.AssumeRolePolicyDocument' \
  --region us-east-1
```

Expected output contains:
```json
{
  "Effect": "Allow",
  "Principal": {
    "AWS": "arn:aws:iam::123456789012:root"
  },
  "Condition": {
    "ArnLike": {
      "aws:PrincipalArn": "arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_DeployAccess_*"
    }
  }
}
```

The trust policy now allows the SSO role to assume the deploy role.

---

## Phase 3: Configure AWS CLI for SSO

Add SSO configuration to your local AWS CLI. This tells the CLI how to log in and which role to assume.

### Step 3.1: Locate AWS Config

Open your AWS CLI configuration file:

```bash
# macOS/Linux
nano ~/.aws/config

# Windows
notepad %USERPROFILE%\.aws\config
```

If the file doesn't exist, create it.

### Step 3.2: Add SSO Session Configuration

Add the following block (replace placeholders):

```ini
[sso-session project]
sso_start_url = https://YOUR-SSO-START-URL
sso_region = YOUR-SSO-REGION
sso_registration_scopes = sso:account:access
```

Example:
```ini
[sso-session project]
sso_start_url = https://d-90661b55d5.awsapps.com/start
sso_region = us-east-1
sso_registration_scopes = sso:account:access
```

### Step 3.3: Add SSO Profile

Add a profile for the member account with the SSO permission set:

```ini
[profile project-sso]
sso_session = project
sso_account_id = MEMBER_ACCOUNT_ID
sso_role_name = DeployAccess
region = us-east-1
```

Example:
```ini
[profile project-sso]
sso_session = project
sso_account_id = 123456789012
sso_role_name = DeployAccess
region = us-east-1
```

### Step 3.4: Add Deploy Role Profile

Add a profile that assumes the scoped deploy role:

```ini
[profile project-deploy]
role_arn = arn:aws:iam::MEMBER_ACCOUNT_ID:role/deploy-role
source_profile = project-sso
region = us-east-1
```

Example:
```ini
[profile project-deploy]
role_arn = arn:aws:iam::123456789012:role/deploy-role
source_profile = project-sso
region = us-east-1
```

### Step 3.5: Save Configuration

Save the file (Ctrl+X in nano, Ctrl+S in notepad).

---

## Phase 4: Test SSO Authentication

### Step 4.1: Login via SSO

Test the SSO login:

```bash
aws sso login --profile project-deploy
```

A browser window opens. Authenticate with your Identity Center username and password. If MFA is configured, complete the MFA challenge.

Expected output:
```
Attempting to automatically open the SSO authorization page in your default browser.
If the browser does not open or you wish to use the manual process, open the following URL:

https://device.sso.us-east-1.amazonaws.com/...

Successfully logged in via SSO.
```

### Step 4.2: Verify SSO Session

Check that your SSO session is active:

```bash
aws sts get-caller-identity --profile project-sso
```

Expected output:
```json
{
  "UserId": "AIDA1234567890ABCDEF:claude_deploy_user",
  "Account": "123456789012",
  "Arn": "arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_DeployAccess_a1b2c3d4e5f6"
}
```

The role ARN matches the SSO role created by Identity Center.

### Step 4.3: Verify Deploy Role Chain

Check that role assumption is working:

```bash
aws sts get-caller-identity --profile project-deploy
```

Expected output:
```json
{
  "UserId": "AIDA1234567890ABCDEF:deployed-session",
  "Account": "123456789012",
  "Arn": "arn:aws:iam::123456789012:role/deploy-role"
}
```

The role ARN shows the deploy role, not the SSO role. This means the profile correctly chained the assumption.

### Step 4.4: Verify CDK Access

Test that CDK can synth:

```bash
export AWS_PROFILE=project-deploy
cdk synth
```

Expected: CloudFormation template is generated in `cdk.out/` without errors.

### Step 4.5: Verify Service Access

Test access to a service (e.g., Bedrock):

```bash
aws bedrock list-foundation-models \
  --region us-east-1 \
  --profile project-deploy \
  --query 'modelSummaries[0].modelId' \
  --output text
```

Expected: Returns a model ID (e.g., `anthropic.claude-3-haiku-20240307-v1:0`), confirming that the deploy role has Bedrock permissions.

---

## Phase 5: Cleanup — Remove IAM User (If Applicable)

If you previously had an IAM user with access keys for this project, deactivate and remove it.

### Step 5.1: Deactivate Access Keys

```bash
# List access keys for the old user
aws iam list-access-keys --user-name old-deploy-user

# Deactivate the key (replace AKIA... with actual key ID)
aws iam update-access-key \
  --user-name old-deploy-user \
  --access-key-id AKIA1234567890ABCDEF \
  --status Inactive
```

### Step 5.2: Re-verify SSO Works Independently

```bash
aws sts get-caller-identity --profile project-deploy
```

Confirm that SSO-based authentication works without the IAM user.

### Step 5.3: Delete IAM User

```bash
# Delete inline policies
aws iam delete-user-policy --user-name old-deploy-user --policy-name inline-policy-name

# Delete the user
aws iam delete-user --user-name old-deploy-user
```

### Step 5.4: Remove Stale Credentials File

If `~/.aws/credentials` has a section for the old user, remove it:

```bash
nano ~/.aws/credentials
```

Delete the `[old-deploy-user]` section and save.

---

## Final Configuration

After Phase 5 completes, your environment is fully migrated to SSO:

### Credentials on Disk

**Before:**
```bash
$ cat ~/.aws/credentials
[old-deploy-user]
aws_access_key_id=AKIA1234567890ABCDEF
aws_secret_access_key=wJalrXUtnFEMI/K7MDENG+39THISISMYACTUALKEY
```

**After:**
```bash
$ ls -la ~/.aws/
config  sso/
$ ls ~/.aws/sso/
cache/  oidc-token/
```

No access keys on disk. Temporary tokens are cached in `~/.aws/sso/cache/` (auto-refresh on next API call).

### CLI Usage

To use the CLI, first login:

```bash
aws sso login --profile project-deploy
```

Then use the profile:

```bash
export AWS_PROFILE=project-deploy

# All subsequent commands use the SSO credentials
cdk deploy
aws s3 ls
aws cloudformation describe-stacks
```

Credentials auto-refresh when they expire (within the 1-hour session limit).

---

## Revocation

To immediately cut off deployment access, you have multiple options:

### Option 1: Remove User (Instant)

In the Identity Center console:
1. Navigate to **Users**
2. Select the user
3. Click **Delete user**

Access is revoked within 1 minute as cached tokens expire and CLI re-authentication fails.

### Option 2: Disable Permission Set Assignment (Instant)

In the Identity Center console:
1. Navigate to **AWS accounts**
2. Select the member account
3. Click **Manage users and groups**
4. Find the user in the assignment list
5. Click **Remove**

Access is revoked within 1 minute.

### Option 3: Delete Permission Set (Instant)

In the Identity Center console:
1. Navigate to **Permission sets**
2. Select the permission set
3. Click **Delete**

Access is revoked for all users assigned to this permission set.

---

## Troubleshooting

### "Access Denied" on `cdk deploy`

The deploy role assumes CDK bootstrap roles, which use the scoped execution policies. If a new AWS action is needed:

1. Identify the action (check error message)
2. Add it to the appropriate execution policy in the IAM CloudFormation template
3. Re-deploy the stack: `aws cloudformation deploy --template-file cloudformation/execution-policies.yaml ...`
4. Re-run `cdk deploy`

### "Unable to resolve AWS account"

SSO session expired. Login again:

```bash
aws sso login --profile project-deploy
aws sts get-caller-identity --profile project-deploy
```

### "Token has expired"

Session duration exceeded. The deploy role's max session is 1 hour. If a deployment is still running after 1 hour:

1. The human should investigate why (deployments should complete in 30 minutes)
2. Restart the deployment with a fresh login:

```bash
aws sso login --profile project-deploy
cdk deploy
```

CloudFormation will resume from where it left off if the stack is still updating.

### "Profile not found"

Check that the profile is in `~/.aws/config`:

```bash
aws configure list --profile project-deploy
```

If not found, re-add it following steps 3.2–3.4.

---

## Interview Talking Points

**"How do you manage AWS credentials?"**

> "Zero long-lived credentials. I use IAM Identity Center with a minimal permission set. The permission set can only assume the deploy role, which is where the actual scoped permissions live. Temporary credentials are cached locally and auto-expire within 1 hour. There's nothing in ~/.aws/credentials. To revoke access, I just remove the Identity Center assignment — no need to hunt down and deactivate access keys."

**"What if someone gets your laptop?"**

> "Even if they have my laptop and my Identity Center password, they can only assume the deploy role — which is scoped to mentorforge-prefixed resources. They can't access resources from other projects, create IAM users, or assume arbitrary roles. And the credentials on disk are temporary — they expire in 1 hour by default, and sooner if Identity Center is configured to refresh them. The laptop would need both my Identity Center credentials AND knowledge of the deploy role ARN to do anything."

**"Why not use temporary credentials from a CI/CD pipeline instead of local development?"**

> "Both use temporary credentials — that's the point. For local dev, SSO provides them. For CI/CD, OIDC federation provides them. Both converge on the same deploy role, so the scoped permissions are maintained in one place. The difference is where the authentication happens: Identity Center for humans, OIDC for GitHub Actions. But the authorization is identical — both assume the same deploy role."

---

## Summary Checklist

- [ ] Phase 1: SSO enabled, user created, permission set created, user assigned
- [ ] Phase 1: SSO role ARN recorded
- [ ] Phase 2: CloudFormation IAM stack updated with SSO role ARN
- [ ] Phase 2: Trust policy verified
- [ ] Phase 3: ~/.aws/config updated with SSO and deploy profiles
- [ ] Phase 4.1: SSO login successful
- [ ] Phase 4.2: SSO session verified
- [ ] Phase 4.3: Deploy role chain verified
- [ ] Phase 4.4: CDK synth works
- [ ] Phase 4.5: Service access verified
- [ ] Phase 5: Old IAM user deactivated/deleted (if applicable)
- [ ] Phase 5: Stale credentials removed from ~/.aws/credentials
- [ ] Final: Zero long-lived credentials on disk
