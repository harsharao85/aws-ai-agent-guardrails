# AWS AI Agent Guardrails — Validation & Development Targets
#
# Prerequisites:
#   pip install cfn-lint
#   gem install cfn-nag  (optional, for security analysis)
#   aws cli v2 installed and configured

.PHONY: lint validate security-scan test clean help

# Default target
help:
	@echo "Available targets:"
	@echo "  make lint           Run cfn-lint on all CloudFormation templates"
	@echo "  make validate       Validate templates via AWS CloudFormation API"
	@echo "  make security-scan  Run cfn-nag security analysis (requires Ruby)"
	@echo "  make test           Run all checks (lint + validate + security-scan)"
	@echo "  make clean          Remove temporary files"

# CloudFormation lint (syntax, best practices, resource spec validation)
lint:
	@echo "=== Running cfn-lint ==="
	cfn-lint cloudformation/*.yaml --format parseable
	@echo "✓ cfn-lint passed"

# Validate templates against the AWS CloudFormation API
# Requires valid AWS credentials
validate:
	@echo "=== Validating templates via AWS API ==="
	aws cloudformation validate-template \
		--template-body file://cloudformation/base.yaml \
		--query 'Description' --output text
	@echo "✓ base.yaml validated"
	aws cloudformation validate-template \
		--template-body file://cloudformation/execution-policies.yaml \
		--query 'Description' --output text
	@echo "✓ execution-policies.yaml validated"

# Security-focused static analysis (optional — requires cfn-nag gem)
security-scan:
	@echo "=== Running cfn-nag security analysis ==="
	@if command -v cfn_nag_scan > /dev/null 2>&1; then \
		cfn_nag_scan --input-path cloudformation/ --output-format txt; \
		echo "✓ cfn-nag scan complete"; \
	else \
		echo "⚠ cfn-nag not installed. Install with: gem install cfn-nag"; \
		echo "  Falling back to cfn-lint only."; \
	fi

# Run all checks
test: lint validate security-scan
	@echo ""
	@echo "=== All checks passed ==="

# Clean up
clean:
	@rm -rf .cfn-lint-cache
	@echo "✓ Cleaned"
