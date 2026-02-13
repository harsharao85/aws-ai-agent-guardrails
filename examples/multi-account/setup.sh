#!/bin/bash
# AWS AI Agent Guardrails - Multi-Account Setup
#
# This script sets up the AI Agent Guardrails infrastructure across multiple AWS accounts.
# It is designed for organizations using AWS Organizations and IAM Identity Center (SSO).
#
# Architecture:
#   - Management Account: Hosts IAM Identity Center configuration and cross-account trust
#   - Member Account(s): Host the actual guardrails infrastructure (Bedrock, Lambda, etc.)
#
# Prerequisites:
#   - AWS CLI v2 installed and configured
#   - AWS CDK v2 installed
#   - jq installed (for JSON parsing)
#   - AWS Organizations enabled with IAM Identity Center configured
#   - Appropriate IAM permissions in both management and member accounts
#
# Usage:
#   ./setup.sh [PROJECT_NAME] [MEMBER_ACCOUNT_ID] [SSO_START_URL]
#
# Example:
#   ./setup.sh ai-agent-project 123456789012 https://d-1234567890.awsapps.com/start

set -euo pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CLOUDFORMATION_DIR="${REPO_ROOT}/cloudformation"

# Parse arguments or prompt for input
PROJECT_NAME="${1:-}"
MEMBER_ACCOUNT_ID="${2:-}"
SSO_START_URL="${3:-}"

if [[ -z "${PROJECT_NAME}" ]]; then
    read -p "Enter project name (used for stack naming): " PROJECT_NAME
    if [[ -z "${PROJECT_NAME}" ]]; then
        echo -e "${RED}Error: Project name is required${NC}"
        exit 1
    fi
fi

if [[ -z "${MEMBER_ACCOUNT_ID}" ]]; then
    read -p "Enter member account ID (12 digits, e.g., 123456789012): " MEMBER_ACCOUNT_ID
    if [[ -z "${MEMBER_ACCOUNT_ID}" ]]; then
        echo -e "${RED}Error: Member account ID is required${NC}"
        exit 1
    fi
fi

if [[ -z "${SSO_START_URL}" ]]; then
    read -p "Enter SSO start URL (e.g., https://d-1234567890.awsapps.com/start): " SSO_START_URL
    if [[ -z "${SSO_START_URL}" ]]; then
        echo -e "${RED}Error: SSO start URL is required${NC}"
        exit 1
    fi
fi

# Validate member account ID format
if ! [[ "${MEMBER_ACCOUNT_ID}" =~ ^[0-9]{12}$ ]]; then
    echo -e "${RED}Error: Member account ID must be 12 digits${NC}"
    exit 1
fi

# Function to print step headers
print_step() {
    echo -e "\n${BLUE}==== $1 ====${NC}"
}

# Function to print section headers
print_section() {
    echo -e "\n${CYAN}>>> $1${NC}"
}

# Function to print success messages
print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

# Function to print warnings
print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

# Function to print error and exit
print_error() {
    echo -e "${RED}✗ $1${NC}"
    exit 1
}

# Function to print informational messages
print_info() {
    echo -e "${BLUE}ℹ $1${NC}"
}

# ==============================================================================
# Prerequisite Checks
# ==============================================================================

print_step "Checking Prerequisites"

# Check AWS CLI
if ! command -v aws &> /dev/null; then
    print_error "AWS CLI is not installed. Visit: https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html"
fi
print_success "AWS CLI found: $(aws --version | cut -d' ' -f1)"

# Check CDK
if ! command -v cdk &> /dev/null; then
    print_error "AWS CDK is not installed. Run: npm install -g aws-cdk"
fi
print_success "AWS CDK found: $(cdk --version)"

# Check jq
if ! command -v jq &> /dev/null; then
    print_error "jq is not installed. Install with: brew install jq (macOS) or apt-get install jq (Linux)"
fi
print_success "jq found: $(jq --version)"

# Check AWS credentials
if ! aws sts get-caller-identity &> /dev/null; then
    print_error "AWS credentials not configured or invalid. Run: aws configure"
fi

CURRENT_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
AWS_REGION=$(aws configure get region || echo "us-east-1")
print_success "Current AWS Account: ${CURRENT_ACCOUNT_ID}"
print_success "AWS Region: ${AWS_REGION}"

# ==============================================================================
# Step 1: IAM Identity Center Setup Instructions (Management Account)
# ==============================================================================

print_step "Step 1: IAM Identity Center Setup (Management Account - Manual)"

echo -e "\n${YELLOW}IMPORTANT: These are manual steps to configure IAM Identity Center in your management account.${NC}"
echo -e "${YELLOW}Please complete these steps before continuing.${NC}\n"

echo -e "${CYAN}Step 1.1: Create an IAM Identity Center Permission Set${NC}"
echo "  1. Sign in to the AWS Management Console with your management account"
echo "  2. Navigate to IAM Identity Center (AWS Single Sign-On)"
echo "  3. Go to Permission Sets → Create Permission Set"
echo "  4. Choose 'Custom Permission Policy'"
echo "  5. Paste the following policy:"
echo ""
cat << 'POLICY'
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "cloudformation:DescribeStacks",
        "cloudformation:DescribeStackResources",
        "iam:GetRole",
        "iam:GetPolicy",
        "iam:ListRolePolicies"
      ],
      "Resource": "*"
    }
  ]
}
POLICY
echo ""
echo "  6. Click 'Next: Tags' and then 'Next: Review'"
echo "  7. Enter name: '${PROJECT_NAME}-GuardrailsSSO'"
echo "  8. Click 'Create'"
echo ""

echo -e "${CYAN}Step 1.2: Create an IAM Identity Center User${NC}"
echo "  1. In IAM Identity Center, go to Users"
echo "  2. Click 'Add User'"
echo "  3. Enter user details (email, first name, last name)"
echo "  4. Click 'Next: Groups' → 'Next: Review' → 'Add User'"
echo ""

echo -e "${CYAN}Step 1.3: Assign Permission Set to User${NC}"
echo "  1. Go to AWS Accounts"
echo "  2. Select the member account (${MEMBER_ACCOUNT_ID})"
echo "  3. Click 'Assign Users or Groups'"
echo "  4. Select the user you created in Step 1.2"
echo "  5. Click 'Next: Permission Sets'"
echo "  6. Select '${PROJECT_NAME}-GuardrailsSSO'"
echo "  7. Click 'Submit'"
echo ""

echo -e "${CYAN}Step 1.4: Configure AWS CLI Profile for Member Account${NC}"
echo "  1. Open your browser and go to: ${SSO_START_URL}"
echo "  2. Sign in with the user created in Step 1.2"
echo "  3. Select the member account (${MEMBER_ACCOUNT_ID})"
echo "  4. Copy the temporary AWS credentials (access key, secret, session token)"
echo ""

read -p "Press Enter after completing the IAM Identity Center setup steps above..."

# ==============================================================================
# Step 2: Configure AWS CLI for Member Account
# ==============================================================================

print_step "Step 2: Configuring AWS CLI for Member Account"

MEMBER_PROFILE_NAME="${PROJECT_NAME}-member-account"

echo -e "\n${CYAN}Creating AWS CLI profile for member account...${NC}"
echo "Profile name: ${MEMBER_PROFILE_NAME}"
echo ""
echo "You will now configure the AWS CLI profile for the member account."
echo "Use the temporary credentials from the IAM Identity Center sign-in link."
echo ""

aws configure \
    --profile "${MEMBER_PROFILE_NAME}" \
    --region "${AWS_REGION}"

if [[ $? -ne 0 ]]; then
    print_error "Failed to configure AWS CLI profile"
fi

# Verify the profile works
if ! aws sts get-caller-identity --profile "${MEMBER_PROFILE_NAME}" &> /dev/null; then
    print_error "Failed to verify AWS CLI profile. Check your credentials and try again."
fi

VERIFIED_ACCOUNT=$(aws sts get-caller-identity --profile "${MEMBER_PROFILE_NAME}" --query Account --output text)

if [[ "${VERIFIED_ACCOUNT}" != "${MEMBER_ACCOUNT_ID}" ]]; then
    print_error "AWS CLI profile is configured for account ${VERIFIED_ACCOUNT}, not ${MEMBER_ACCOUNT_ID}"
fi

print_success "AWS CLI profile configured and verified for account ${MEMBER_ACCOUNT_ID}"

# ==============================================================================
# Step 3: Deploy CloudFormation Stacks to Member Account
# ==============================================================================

print_step "Step 3: Deploying CloudFormation Stacks to Member Account"

# Generate a cross-account trust policy
CROSS_ACCOUNT_PRINCIPAL="arn:aws:iam::${CURRENT_ACCOUNT_ID}:root"

BASE_STACK_NAME="${PROJECT_NAME}-guardrails-base"
EXEC_STACK_NAME="${PROJECT_NAME}-guardrails-execution"

echo -e "\n${CYAN}Deploying base infrastructure stack...${NC}"
echo "Stack name: ${BASE_STACK_NAME}"

aws cloudformation deploy \
    --template-file "${CLOUDFORMATION_DIR}/base.yaml" \
    --stack-name "${BASE_STACK_NAME}" \
    --parameter-overrides \
        ProjectName="${PROJECT_NAME}" \
        TrustedPrincipalArn="${CROSS_ACCOUNT_PRINCIPAL}" \
    --region "${AWS_REGION}" \
    --profile "${MEMBER_PROFILE_NAME}" \
    --no-fail-on-empty-changeset \
    --capabilities CAPABILITY_NAMED_IAM

if [[ $? -ne 0 ]]; then
    print_error "Failed to deploy base stack to member account"
fi
print_success "Base infrastructure stack deployed to member account"

echo -e "\n${CYAN}Deploying execution policies stack...${NC}"
echo "Stack name: ${EXEC_STACK_NAME}"

aws cloudformation deploy \
    --template-file "${CLOUDFORMATION_DIR}/execution-policies.yaml" \
    --stack-name "${EXEC_STACK_NAME}" \
    --parameter-overrides \
        ProjectName="${PROJECT_NAME}" \
    --region "${AWS_REGION}" \
    --profile "${MEMBER_PROFILE_NAME}" \
    --no-fail-on-empty-changeset \
    --capabilities CAPABILITY_NAMED_IAM

if [[ $? -ne 0 ]]; then
    print_error "Failed to deploy execution policies stack to member account"
fi
print_success "Execution policies stack deployed to member account"

# ==============================================================================
# Step 4: Extract Policy ARNs and Bootstrap CDK
# ==============================================================================

print_step "Step 4: Extracting Policy ARNs and Bootstrapping CDK"

# Get outputs from base stack (member account)
BASE_STACK_OUTPUTS=$(aws cloudformation describe-stacks \
    --stack-name "${BASE_STACK_NAME}" \
    --region "${AWS_REGION}" \
    --profile "${MEMBER_PROFILE_NAME}" \
    --query 'Stacks[0].Outputs' \
    --output json)

# Get outputs from execution stack (member account)
EXEC_STACK_OUTPUTS=$(aws cloudformation describe-stacks \
    --stack-name "${EXEC_STACK_NAME}" \
    --region "${AWS_REGION}" \
    --profile "${MEMBER_PROFILE_NAME}" \
    --query 'Stacks[0].Outputs' \
    --output json)

# Extract ARNs from actual CloudFormation outputs
# base.yaml exports: PermissionBoundaryArn, DeployRoleArn
# execution-policies.yaml exports: CFNExecutionPolicyArns
PERMISSION_BOUNDARY_ARN=$(echo "${BASE_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="PermissionBoundaryArn") | .OutputValue // empty')
DEPLOY_ROLE_ARN=$(echo "${BASE_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="DeployRoleArn") | .OutputValue // empty')
CFN_EXECUTION_POLICY_ARNS=$(echo "${EXEC_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="CFNExecutionPolicyArns") | .OutputValue // empty')

if [[ -n "${PERMISSION_BOUNDARY_ARN}" ]]; then
    print_success "Permission Boundary ARN: ${PERMISSION_BOUNDARY_ARN}"
else
    print_warning "Could not extract PermissionBoundaryArn from base stack outputs"
fi
if [[ -n "${DEPLOY_ROLE_ARN}" ]]; then
    print_success "Deploy Role ARN: ${DEPLOY_ROLE_ARN}"
else
    print_warning "Could not extract DeployRoleArn from base stack outputs"
fi
if [[ -n "${CFN_EXECUTION_POLICY_ARNS}" ]]; then
    print_success "CFN Execution Policy ARNs: ${CFN_EXECUTION_POLICY_ARNS}"
else
    print_warning "Could not extract CFNExecutionPolicyArns from execution stack outputs"
fi

echo -e "\n${CYAN}Running CDK bootstrap with scoped execution policies and permission boundary...${NC}"

# Build bootstrap flags based on extracted outputs
BOOTSTRAP_FLAGS=""

if [[ -n "${CFN_EXECUTION_POLICY_ARNS}" ]]; then
    # Layer 3: Scoped execution policies limit what CloudFormation can do
    BOOTSTRAP_FLAGS="${BOOTSTRAP_FLAGS} --cloudformation-execution-policies ${CFN_EXECUTION_POLICY_ARNS}"
    print_success "Using scoped execution policies (Layer 3)"
else
    print_warning "No execution policy ARNs found — CDK will use default AdministratorAccess"
fi

if [[ -n "${PERMISSION_BOUNDARY_ARN}" ]]; then
    # Layer 2: Permission boundary caps all CDK-created roles
    BOOTSTRAP_FLAGS="${BOOTSTRAP_FLAGS} --custom-permissions-boundary ${PROJECT_NAME}-permission-boundary"
    print_success "Using permission boundary (Layer 2)"
else
    print_warning "No permission boundary found — CDK-created roles will have no boundary"
fi

if [[ -z "${BOOTSTRAP_FLAGS}" ]]; then
    print_warning "Bootstrapping without guardrails — both Layer 2 and Layer 3 missing"
fi

cdk bootstrap \
    aws://${MEMBER_ACCOUNT_ID}/${AWS_REGION} \
    ${BOOTSTRAP_FLAGS} \
    --region "${AWS_REGION}" \
    --profile "${MEMBER_PROFILE_NAME}"

if [[ $? -ne 0 ]]; then
    print_error "CDK bootstrap failed"
fi
print_success "CDK bootstrap completed successfully"

# ==============================================================================
# Step 5: Generate AWS CLI Profile Configuration
# ==============================================================================

print_step "Step 5: Saving AWS CLI Profile Configuration"

echo -e "\n${CYAN}AWS CLI profile configuration:${NC}"
echo ""
echo "Your AWS CLI profile '${MEMBER_PROFILE_NAME}' has been configured."
echo ""
echo "To use this profile in the future, you can either:"
echo "  1. Use the --profile flag: aws --profile ${MEMBER_PROFILE_NAME} <command>"
echo "  2. Set the environment variable: export AWS_PROFILE=${MEMBER_PROFILE_NAME}"
echo ""

# Create a profile configuration file for reference
PROFILE_CONFIG_FILE="${SCRIPT_DIR}/profile-config-${PROJECT_NAME}.txt"
cat > "${PROFILE_CONFIG_FILE}" << EOF
AWS CLI Profile: ${MEMBER_PROFILE_NAME}

To use this profile, add to ~/.aws/config (or update existing profile):

[profile ${MEMBER_PROFILE_NAME}]
region = ${AWS_REGION}
# Other settings from your aws configure step

To use this profile in terminal:
  export AWS_PROFILE=${MEMBER_PROFILE_NAME}
  aws s3 ls

Or with individual commands:
  aws --profile ${MEMBER_PROFILE_NAME} cloudformation describe-stacks

Member Account ID: ${MEMBER_ACCOUNT_ID}
EOF

print_success "Profile configuration saved to: ${PROFILE_CONFIG_FILE}"

# ==============================================================================
# Summary and Next Steps
# ==============================================================================

print_step "Multi-Account Setup Complete!"

echo -e "\n${GREEN}Summary:${NC}"
echo "  Project Name:             ${PROJECT_NAME}"
echo "  Management Account ID:    ${CURRENT_ACCOUNT_ID}"
echo "  Member Account ID:        ${MEMBER_ACCOUNT_ID}"
echo "  AWS Region:               ${AWS_REGION}"
echo "  AWS CLI Profile:          ${MEMBER_PROFILE_NAME}"
echo "  Base Stack Name:          ${BASE_STACK_NAME}"
echo "  Execution Stack Name:     ${EXEC_STACK_NAME}"
echo ""
if [[ -n "${PERMISSION_BOUNDARY_ARN}" ]]; then
    echo "  Permission Boundary:      ${PERMISSION_BOUNDARY_ARN}"
fi
if [[ -n "${DEPLOY_ROLE_ARN}" ]]; then
    echo "  Deploy Role:              ${DEPLOY_ROLE_ARN}"
fi
if [[ -n "${CFN_EXECUTION_POLICY_ARNS}" ]]; then
    echo "  Execution Policies:       ${CFN_EXECUTION_POLICY_ARNS}"
fi
echo ""

echo -e "${YELLOW}Next Steps:${NC}"
echo "  1. Review the deployed stacks in AWS CloudFormation console (member account)"
echo "  2. Set your AWS profile: export AWS_PROFILE=${MEMBER_PROFILE_NAME}"
echo "  3. Configure your CDK app to use the permission boundary and execution policies"
echo "  4. Deploy your CDK stacks: cdk deploy --all"
echo ""

echo -e "${BLUE}Useful Commands:${NC}"
echo "  View member account stacks:"
echo "    aws --profile ${MEMBER_PROFILE_NAME} cloudformation describe-stacks --region ${AWS_REGION}"
echo ""
echo "  Get permission boundary ARN:"
echo "    aws --profile ${MEMBER_PROFILE_NAME} cloudformation describe-stacks \\
      --stack-name ${BASE_STACK_NAME} --region ${AWS_REGION} \\
      --query 'Stacks[0].Outputs[?OutputKey==\`PermissionBoundaryArn\`].OutputValue' --output text"
echo ""

echo -e "${BLUE}For more information:${NC}"
echo "  - Architecture: ${REPO_ROOT}/docs/architecture.md"
echo "  - SSO Setup: ${REPO_ROOT}/docs/sso-setup-guide.md"
echo "  - Security audit: ${REPO_ROOT}/docs/security-audit.md"
echo "  - FAQ: ${REPO_ROOT}/docs/faq.md"
