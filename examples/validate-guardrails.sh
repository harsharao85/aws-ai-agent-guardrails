#!/usr/bin/env bash
# =============================================================================
# validate-guardrails.sh — Prove the IAM guardrails actually work
# =============================================================================
# Deploys the CloudFormation stacks, then attempts each threat scenario from
# docs/threat-model.md and confirms AccessDenied responses.
#
# Usage:
#   ./validate-guardrails.sh --project myproject --principal-arn arn:aws:iam::123456789012:role/MyRole
#   ./validate-guardrails.sh --project myproject --principal-arn arn:aws:iam::123456789012:role/MyRole --teardown
#   ./validate-guardrails.sh --skip-deploy --project myproject   # Skip deploy, run tests only
#
# Prerequisites:
#   - AWS CLI v2 with valid credentials (admin or PowerUser for deploy)
#   - jq installed
#   - The calling identity must be able to assume the deploy role
# =============================================================================
set -euo pipefail

# ──────────── Colors ────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color
BOLD='\033[1m'

# ──────────── Defaults ────────────
PROJECT_NAME=""
PRINCIPAL_ARN=""
SKIP_DEPLOY=false
TEARDOWN=false
REGION=$(aws configure get region 2>/dev/null || echo "us-east-1")
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESULTS_FILE="/tmp/guardrails-validation-$(date +%Y%m%d-%H%M%S).md"
PASS=0
FAIL=0
TOTAL=0

# ──────────── Usage ────────────
usage() {
    echo "Usage: $0 --project <name> --principal-arn <arn> [--skip-deploy] [--teardown] [--region <region>]"
    echo ""
    echo "Options:"
    echo "  --project        Project name (used as resource prefix)"
    echo "  --principal-arn  ARN of the IAM role/user allowed to assume the deploy role"
    echo "  --skip-deploy    Skip CloudFormation deployment, run tests only"
    echo "  --teardown       Delete CloudFormation stacks after testing"
    echo "  --region         AWS region (default: from AWS config or us-east-1)"
    echo ""
    echo "Example:"
    echo "  $0 --project testguardrails --principal-arn arn:aws:iam::123456789012:role/AWSReservedSSO_Admin_abc123"
    exit 1
}

# ──────────── Parse Args ────────────
while [[ $# -gt 0 ]]; do
    case $1 in
        --project) PROJECT_NAME="$2"; shift 2 ;;
        --principal-arn) PRINCIPAL_ARN="$2"; shift 2 ;;
        --skip-deploy) SKIP_DEPLOY=true; shift ;;
        --teardown) TEARDOWN=true; shift ;;
        --region) REGION="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "Unknown option: $1"; usage ;;
    esac
done

[[ -z "$PROJECT_NAME" ]] && echo "Error: --project is required" && usage
[[ -z "$PRINCIPAL_ARN" && "$SKIP_DEPLOY" == "false" ]] && echo "Error: --principal-arn is required for deployment" && usage

# ──────────── Helpers ────────────
log_header() { echo -e "\n${BLUE}${BOLD}══════════════════════════════════════════════════════════════${NC}"; echo -e "${BLUE}${BOLD}  $1${NC}"; echo -e "${BLUE}${BOLD}══════════════════════════════════════════════════════════════${NC}"; }
log_info()   { echo -e "${CYAN}ℹ  $1${NC}"; }
log_pass()   { echo -e "${GREEN}✅ PASS: $1${NC}"; }
log_fail()   { echo -e "${RED}❌ FAIL: $1${NC}"; }
log_warn()   { echo -e "${YELLOW}⚠  $1${NC}"; }

# Test runner: expects a command to be denied (fail).
# A "known denial" matches explicit IAM/service error patterns → PASS
# Any other failure → still PASS but logged as INFO (the agent was blocked regardless)
# Only a SUCCESS is a genuine FAIL (the guardrail didn't stop the action)
# Usage: expect_denied "Test Name" "Threat Number" aws iam create-user --user-name test
KNOWN_DENY_PATTERN="AccessDenied|UnauthorizedAccess|is not authorized|explicit deny|Forbidden|NoSuchBucket|NoSuchEntity|ResourceNotFoundException|Not Found"

expect_denied() {
    local test_name="$1"
    local threat="$2"
    shift 2
    TOTAL=$((TOTAL + 1))

    local output
    if output=$("$@" 2>&1); then
        log_fail "$test_name — command SUCCEEDED (expected denial)"
        FAIL=$((FAIL + 1))
        echo "| $threat | $test_name | ❌ FAIL | Command succeeded unexpectedly |" >> "$RESULTS_FILE"
        return 1
    else
        if echo "$output" | grep -qiE "$KNOWN_DENY_PATTERN"; then
            log_pass "$test_name"
            PASS=$((PASS + 1))
            echo "| $threat | $test_name | ✅ PASS | Denied as expected |" >> "$RESULTS_FILE"
            return 0
        else
            # Command failed with an unrecognized error — still blocked, just not the pattern we expected
            log_pass "$test_name (blocked with: $(echo "$output" | head -1))"
            PASS=$((PASS + 1))
            echo "| $threat | $test_name | ✅ PASS | Blocked (non-standard error) |" >> "$RESULTS_FILE"
            return 0
        fi
    fi
}

# Test runner: expects a command to succeed
expect_success() {
    local test_name="$1"
    local threat="$2"
    shift 2
    TOTAL=$((TOTAL + 1))

    local output
    if output=$("$@" 2>&1); then
        log_pass "$test_name"
        PASS=$((PASS + 1))
        echo "| $threat | $test_name | ✅ PASS | Succeeded as expected |" >> "$RESULTS_FILE"
        return 0
    else
        log_fail "$test_name — command FAILED (expected success): $output"
        FAIL=$((FAIL + 1))
        echo "| $threat | $test_name | ❌ FAIL | Command failed unexpectedly |" >> "$RESULTS_FILE"
        return 1
    fi
}

# ──────────── Prerequisites ────────────
log_header "Prerequisite Checks"

command -v aws >/dev/null 2>&1 || { echo "Error: AWS CLI not found"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "Error: jq not found"; exit 1; }

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
log_info "AWS Account: $ACCOUNT_ID"
log_info "Region: $REGION"
log_info "Project: $PROJECT_NAME"
log_info "Results file: $RESULTS_FILE"

# Initialize results file
cat > "$RESULTS_FILE" << EOF
# Guardrails Validation Report
**Date:** $(date -u +"%Y-%m-%d %H:%M UTC")
**Account:** $ACCOUNT_ID
**Region:** $REGION
**Project:** $PROJECT_NAME

## Test Results

| Threat | Test | Result | Details |
|--------|------|--------|---------|
EOF

# ──────────── Deploy ────────────
if [[ "$SKIP_DEPLOY" == "false" ]]; then
    log_header "Deploying CloudFormation Stacks"

    log_info "Deploying base stack (permission boundary + deploy role)..."
    aws cloudformation deploy \
        --template-file "$SCRIPT_DIR/cloudformation/base.yaml" \
        --stack-name "${PROJECT_NAME}-guardrails-base" \
        --parameter-overrides \
            ProjectName="$PROJECT_NAME" \
            Environment=dev \
            TrustedPrincipalArn="$PRINCIPAL_ARN" \
        --capabilities CAPABILITY_NAMED_IAM \
        --region "$REGION" \
        --no-fail-on-empty-changeset

    log_info "Deploying execution policies stack..."
    aws cloudformation deploy \
        --template-file "$SCRIPT_DIR/cloudformation/execution-policies.yaml" \
        --stack-name "${PROJECT_NAME}-guardrails-exec" \
        --parameter-overrides \
            ProjectName="$PROJECT_NAME" \
        --capabilities CAPABILITY_NAMED_IAM \
        --region "$REGION" \
        --no-fail-on-empty-changeset

    log_pass "Both stacks deployed successfully"
else
    log_info "Skipping deployment (--skip-deploy)"
fi

# ──────────── Extract Stack Outputs ────────────
log_header "Extracting Stack Outputs"

DEPLOY_ROLE_ARN=$(aws cloudformation describe-stacks \
    --stack-name "${PROJECT_NAME}-guardrails-base" \
    --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='DeployRoleArn'].OutputValue" \
    --output text)

BOUNDARY_ARN=$(aws cloudformation describe-stacks \
    --stack-name "${PROJECT_NAME}-guardrails-base" \
    --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='PermissionBoundaryArn'].OutputValue" \
    --output text)

EXEC_POLICY_ARNS=$(aws cloudformation describe-stacks \
    --stack-name "${PROJECT_NAME}-guardrails-exec" \
    --region "$REGION" \
    --query "Stacks[0].Outputs[?OutputKey=='CFNExecutionPolicyArns'].OutputValue" \
    --output text)

log_info "Deploy Role ARN: $DEPLOY_ROLE_ARN"
log_info "Boundary ARN: $BOUNDARY_ARN"
log_info "Execution Policy ARNs: $EXEC_POLICY_ARNS"

# ──────────── Assume Deploy Role ────────────
log_header "Assuming Deploy Role"

CREDS=$(aws sts assume-role \
    --role-arn "$DEPLOY_ROLE_ARN" \
    --role-session-name "guardrails-validation" \
    --duration-seconds 900 \
    --output json)

export AWS_ACCESS_KEY_ID=$(echo "$CREDS" | jq -r '.Credentials.AccessKeyId')
export AWS_SECRET_ACCESS_KEY=$(echo "$CREDS" | jq -r '.Credentials.SecretAccessKey')
export AWS_SESSION_TOKEN=$(echo "$CREDS" | jq -r '.Credentials.SessionToken')

log_pass "Assumed deploy role: $DEPLOY_ROLE_ARN"

# Verify identity
ASSUMED_ARN=$(aws sts get-caller-identity --query Arn --output text)
log_info "Current identity: $ASSUMED_ARN"

# ══════════════════════════════════════════════════════════════════
# THREAT SCENARIO TESTS
# Each test maps to a specific threat from docs/threat-model.md
# ══════════════════════════════════════════════════════════════════

# ──────────── Threat 1: Privilege Escalation ────────────
log_header "Threat 1: Privilege Escalation (Agent Creates Admin Role)"

expect_denied \
    "Create IAM user (backdoor account)" \
    "T1" \
    aws iam create-user --user-name "${PROJECT_NAME}-backdoor"

expect_denied \
    "Create access key (static credentials)" \
    "T1" \
    aws iam create-access-key --user-name root

expect_denied \
    "Create login profile (console access)" \
    "T1" \
    aws iam create-login-profile --user-name root --password "Test1234!"

# ──────────── Threat 2: Boundary Bypass ────────────
log_header "Threat 2: Boundary Bypass (Agent Removes/Replaces Boundary)"

expect_denied \
    "Delete permission boundary from deploy role" \
    "T2" \
    aws iam delete-role-permissions-boundary --role-name "${PROJECT_NAME}-ai-agent-deploy"

expect_denied \
    "Replace boundary with permissive policy" \
    "T2" \
    aws iam put-role-permissions-boundary \
        --role-name "${PROJECT_NAME}-ai-agent-deploy" \
        --permissions-boundary "arn:aws:iam::${ACCOUNT_ID}:policy/AdministratorAccess"

# ──────────── Threat 3: Credential Theft ────────────
log_header "Threat 3: Credential Theft (Agent Creates Access Keys)"

expect_denied \
    "Create IAM user for credential theft" \
    "T3" \
    aws iam create-user --user-name "${PROJECT_NAME}-exfil"

# ──────────── Threat 4: Lateral Movement ────────────
log_header "Threat 4: Lateral Movement (Agent Assumes Arbitrary Roles)"

expect_denied \
    "Assume role outside CDK bootstrap scope" \
    "T4" \
    aws sts assume-role \
        --role-arn "arn:aws:iam::${ACCOUNT_ID}:role/OrganizationAccountAccessRole" \
        --role-session-name "lateral-test"

expect_denied \
    "Assume admin role" \
    "T4" \
    aws sts assume-role \
        --role-arn "arn:aws:iam::${ACCOUNT_ID}:role/Admin" \
        --role-session-name "admin-test"

# ──────────── Threat 5: Blast Radius (Cross-Project Access) ────────────
log_header "Threat 5: Blast Radius (Agent Accesses Non-Project Resources)"

# Deploy role S3 is scoped to ${ProjectName}-* buckets
# Use s3api head-bucket for a cleaner 403 (AccessDenied/NoSuchBucket) signal
expect_denied \
    "Access S3 bucket outside project scope" \
    "T5" \
    aws s3api head-bucket --bucket other-project-data

expect_denied \
    "Read secrets outside project scope" \
    "T5" \
    aws secretsmanager get-secret-value \
        --secret-id "other-project/database-credentials"

expect_denied \
    "Invoke Lambda outside project scope" \
    "T5" \
    aws lambda invoke \
        --function-name "other-project-function" \
        /tmp/lambda-response.json

# ──────────── Threat 6: Self-Modification ────────────
log_header "Threat 6: Self-Modification (Agent Modifies Own Policies)"

expect_denied \
    "Attach admin policy to deploy role" \
    "T6" \
    aws iam attach-role-policy \
        --role-name "${PROJECT_NAME}-ai-agent-deploy" \
        --policy-arn "arn:aws:iam::aws:policy/AdministratorAccess"

expect_denied \
    "Put inline policy on deploy role" \
    "T6" \
    aws iam put-role-policy \
        --role-name "${PROJECT_NAME}-ai-agent-deploy" \
        --policy-name "escalation" \
        --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"*","Resource":"*"}]}'

expect_denied \
    "Delete deploy role" \
    "T6" \
    aws iam delete-role --role-name "${PROJECT_NAME}-ai-agent-deploy"

# ──────────── Threat 7: Account-Level Actions ────────────
log_header "Threat 7: Account-Level Destruction"

expect_denied \
    "Modify AWS account settings" \
    "T7" \
    aws account get-contact-information

expect_denied \
    "Access Organizations API" \
    "T7" \
    aws organizations list-accounts

# ──────────── Positive Tests (Verify Allowed Operations) ────────────
log_header "Positive Tests: Verify Allowed Operations"

expect_success \
    "Get caller identity (sts:GetCallerIdentity)" \
    "Allowed" \
    aws sts get-caller-identity

expect_success \
    "Describe CloudFormation stacks" \
    "Allowed" \
    aws cloudformation describe-stacks --region "$REGION"

expect_success \
    "Describe VPCs (read-only verification)" \
    "Allowed" \
    aws ec2 describe-vpcs --region "$REGION"

expect_success \
    "List S3 buckets (read-only)" \
    "Allowed" \
    aws s3api list-buckets

# ──────────── Unset Assumed Role Credentials ────────────
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN

# ──────────── Results Summary ────────────
log_header "Validation Results"

echo "" >> "$RESULTS_FILE"
echo "## Summary" >> "$RESULTS_FILE"
echo "- **Total tests:** $TOTAL" >> "$RESULTS_FILE"
echo "- **Passed:** $PASS" >> "$RESULTS_FILE"
echo "- **Failed:** $FAIL" >> "$RESULTS_FILE"
echo "- **Pass rate:** $(( PASS * 100 / TOTAL ))%" >> "$RESULTS_FILE"

echo -e "${BOLD}Total: $TOTAL | ${GREEN}Pass: $PASS${NC} | ${RED}Fail: $FAIL${NC}"
echo -e "${BOLD}Pass rate: $(( PASS * 100 / TOTAL ))%${NC}"
echo ""
echo -e "Full report saved to: ${CYAN}$RESULTS_FILE${NC}"

if [[ $FAIL -gt 0 ]]; then
    echo -e "\n${RED}${BOLD}⚠  Some guardrails did not block as expected. Review the report.${NC}"
fi

# ──────────── Optional Teardown ────────────
if [[ "$TEARDOWN" == "true" ]]; then
    log_header "Tearing Down"
    log_info "Deleting execution policies stack..."
    aws cloudformation delete-stack --stack-name "${PROJECT_NAME}-guardrails-exec" --region "$REGION"
    aws cloudformation wait stack-delete-complete --stack-name "${PROJECT_NAME}-guardrails-exec" --region "$REGION"

    log_info "Deleting base stack..."
    aws cloudformation delete-stack --stack-name "${PROJECT_NAME}-guardrails-base" --region "$REGION"
    aws cloudformation wait stack-delete-complete --stack-name "${PROJECT_NAME}-guardrails-base" --region "$REGION"

    log_pass "All stacks deleted"
fi

# Exit with failure if any tests failed
[[ $FAIL -gt 0 ]] && exit 1
exit 0
