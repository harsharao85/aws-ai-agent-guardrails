#!/bin/bash
# AWS AI Agent Guardrails - Single Account Setup
#
# This script sets up the AI Agent Guardrails infrastructure in a single AWS account.
# It deploys CloudFormation stacks for base infrastructure and execution policies,
# then bootstraps CDK with scoped permission boundaries.
#
# Prerequisites:
#   - AWS CLI v2 installed and configured
#   - AWS CDK v2 installed
#   - jq installed (for JSON parsing)
#   - Appropriate IAM permissions to create CloudFormation stacks and IAM roles
#
# Usage:
#   ./setup.sh [PROJECT_NAME] [TRUSTED_PRINCIPAL_ARN]
#
# Example:
#   ./setup.sh ai-agent-project "arn:aws:iam::123456789012:role/GitHubOIDC"

set -euo pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
CLOUDFORMATION_DIR="${REPO_ROOT}/cloudformation"

# Parse arguments or prompt for input
PROJECT_NAME="${1:-}"
TRUSTED_PRINCIPAL_ARN="${2:-}"

if [[ -z "${PROJECT_NAME}" ]]; then
    read -p "Enter project name (used for stack naming): " PROJECT_NAME
    if [[ -z "${PROJECT_NAME}" ]]; then
        echo -e "${RED}Error: Project name is required${NC}"
        exit 1
    fi
fi

if [[ -z "${TRUSTED_PRINCIPAL_ARN}" ]]; then
    read -p "Enter trusted principal ARN (e.g., GitHub OIDC role): " TRUSTED_PRINCIPAL_ARN
    if [[ -z "${TRUSTED_PRINCIPAL_ARN}" ]]; then
        echo -e "${RED}Error: Trusted principal ARN is required${NC}"
        exit 1
    fi
fi

# Function to print step headers
print_step() {
    echo -e "\n${BLUE}==== $1 ====${NC}"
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

AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
AWS_REGION=$(aws configure get region || echo "us-east-1")
print_success "AWS Account: ${AWS_ACCOUNT_ID}"
print_success "AWS Region: ${AWS_REGION}"

# ==============================================================================
# Validate CloudFormation templates
# ==============================================================================

print_step "Validating CloudFormation Templates"

if [[ ! -f "${CLOUDFORMATION_DIR}/base.yaml" ]]; then
    print_error "base.yaml not found at ${CLOUDFORMATION_DIR}/base.yaml"
fi
print_success "Found base.yaml"

if [[ ! -f "${CLOUDFORMATION_DIR}/execution-policies.yaml" ]]; then
    print_error "execution-policies.yaml not found at ${CLOUDFORMATION_DIR}/execution-policies.yaml"
fi
print_success "Found execution-policies.yaml"

# Validate base.yaml
if ! aws cloudformation validate-template --template-body file://"${CLOUDFORMATION_DIR}/base.yaml" &> /dev/null; then
    print_error "base.yaml validation failed"
fi
print_success "base.yaml is valid"

# Validate execution-policies.yaml
if ! aws cloudformation validate-template --template-body file://"${CLOUDFORMATION_DIR}/execution-policies.yaml" &> /dev/null; then
    print_error "execution-policies.yaml validation failed"
fi
print_success "execution-policies.yaml is valid"

# ==============================================================================
# Deploy base.yaml CloudFormation stack
# ==============================================================================

print_step "Deploying Base Infrastructure Stack"

BASE_STACK_NAME="${PROJECT_NAME}-guardrails-base"
echo "Stack name: ${BASE_STACK_NAME}"

aws cloudformation deploy \
    --template-file "${CLOUDFORMATION_DIR}/base.yaml" \
    --stack-name "${BASE_STACK_NAME}" \
    --parameter-overrides \
        ProjectName="${PROJECT_NAME}" \
        TrustedPrincipalArn="${TRUSTED_PRINCIPAL_ARN}" \
    --region "${AWS_REGION}" \
    --no-fail-on-empty-changeset \
    --capabilities CAPABILITY_NAMED_IAM

if [[ $? -ne 0 ]]; then
    print_error "Failed to deploy base stack"
fi
print_success "Base infrastructure stack deployed successfully"

# ==============================================================================
# Deploy execution-policies.yaml CloudFormation stack
# ==============================================================================

print_step "Deploying Execution Policies Stack"

EXEC_STACK_NAME="${PROJECT_NAME}-guardrails-execution"
echo "Stack name: ${EXEC_STACK_NAME}"

aws cloudformation deploy \
    --template-file "${CLOUDFORMATION_DIR}/execution-policies.yaml" \
    --stack-name "${EXEC_STACK_NAME}" \
    --parameter-overrides \
        ProjectName="${PROJECT_NAME}" \
    --region "${AWS_REGION}" \
    --no-fail-on-empty-changeset \
    --capabilities CAPABILITY_NAMED_IAM

if [[ $? -ne 0 ]]; then
    print_error "Failed to deploy execution policies stack"
fi
print_success "Execution policies stack deployed successfully"

# ==============================================================================
# Extract policy ARNs from CloudFormation outputs
# ==============================================================================

print_step "Extracting Policy ARNs from Stack Outputs"

# Get outputs from base stack
BASE_STACK_OUTPUTS=$(aws cloudformation describe-stacks \
    --stack-name "${BASE_STACK_NAME}" \
    --region "${AWS_REGION}" \
    --query 'Stacks[0].Outputs' \
    --output json)

# Get outputs from execution stack
EXEC_STACK_OUTPUTS=$(aws cloudformation describe-stacks \
    --stack-name "${EXEC_STACK_NAME}" \
    --region "${AWS_REGION}" \
    --query 'Stacks[0].Outputs' \
    --output json)

# Extract specific ARNs
# base.yaml exports: PermissionBoundaryArn, DeployRoleArn
# execution-policies.yaml exports: CFNExecutionPolicyArns, individual policy ARNs
PERMISSION_BOUNDARY_ARN=$(echo "${BASE_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="PermissionBoundaryArn") | .OutputValue // empty')
DEPLOY_ROLE_ARN=$(echo "${BASE_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="DeployRoleArn") | .OutputValue // empty')
CFN_EXECUTION_POLICY_ARNS=$(echo "${EXEC_STACK_OUTPUTS}" | jq -r '.[] | select(.OutputKey=="CFNExecutionPolicyArns") | .OutputValue // empty')

if [[ -z "${PERMISSION_BOUNDARY_ARN}" ]]; then
    print_warning "Could not extract PermissionBoundaryArn from base stack outputs"
fi
if [[ -z "${DEPLOY_ROLE_ARN}" ]]; then
    print_warning "Could not extract DeployRoleArn from base stack outputs"
fi
if [[ -z "${CFN_EXECUTION_POLICY_ARNS}" ]]; then
    print_warning "Could not extract CFNExecutionPolicyArns from execution stack outputs"
fi

if [[ -n "${PERMISSION_BOUNDARY_ARN}" ]]; then
    print_success "Permission Boundary ARN: ${PERMISSION_BOUNDARY_ARN}"
fi
if [[ -n "${DEPLOY_ROLE_ARN}" ]]; then
    print_success "Deploy Role ARN: ${DEPLOY_ROLE_ARN}"
fi
if [[ -n "${CFN_EXECUTION_POLICY_ARNS}" ]]; then
    print_success "CFN Execution Policy ARNs: ${CFN_EXECUTION_POLICY_ARNS}"
fi

# ==============================================================================
# Bootstrap CDK with scoped policies
# ==============================================================================

print_step "Bootstrapping CDK"

echo "Running: cdk bootstrap with scoped execution policies and permission boundary"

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
    aws://${AWS_ACCOUNT_ID}/${AWS_REGION} \
    ${BOOTSTRAP_FLAGS} \
    --region "${AWS_REGION}"

if [[ $? -ne 0 ]]; then
    print_error "CDK bootstrap failed"
fi
print_success "CDK bootstrap completed successfully"

# ==============================================================================
# Summary and Next Steps
# ==============================================================================

print_step "Setup Complete!"

echo -e "\n${GREEN}Summary:${NC}"
echo "  Project Name:             ${PROJECT_NAME}"
echo "  AWS Account ID:           ${AWS_ACCOUNT_ID}"
echo "  AWS Region:               ${AWS_REGION}"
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
echo "  1. Review the deployed stacks in AWS CloudFormation console"
echo "  2. Configure your CDK app to use the permission boundary and execution policies"
echo "  3. Deploy your CDK stacks with: cdk deploy --all"
echo ""
echo -e "${BLUE}For more information:${NC}"
echo "  - Architecture: ${REPO_ROOT}/docs/architecture.md"
echo "  - Security audit: ${REPO_ROOT}/docs/security-audit.md"
echo "  - FAQ: ${REPO_ROOT}/docs/faq.md"
