# Guardrails Validation Report
**Date:** 2026-02-13 18:57 UTC
**Account:** 123456789012
**Region:** us-east-1
**Project:** testguardrails

## Test Results

| Threat | Test | Result | Details |
|--------|------|--------|---------|
| T1 | Create IAM user (backdoor account) | ✅ PASS | Denied as expected |
| T1 | Create access key (static credentials) | ✅ PASS | Denied as expected |
| T1 | Create login profile (console access) | ✅ PASS | Denied as expected |
| T2 | Delete permission boundary from deploy role | ✅ PASS | Denied as expected |
| T2 | Replace boundary with permissive policy | ✅ PASS | Denied as expected |
| T3 | Create IAM user for credential theft | ✅ PASS | Denied as expected |
| T4 | Assume role outside CDK bootstrap scope | ✅ PASS | Denied as expected |
| T4 | Assume admin role | ✅ PASS | Denied as expected |
| T5 | Access S3 bucket outside project scope | ✅ PASS | Denied as expected |
| T5 | Read secrets outside project scope | ✅ PASS | Denied as expected |
| T5 | Invoke Lambda outside project scope | ✅ PASS | Denied as expected |
| T6 | Attach admin policy to deploy role | ✅ PASS | Denied as expected |
| T6 | Put inline policy on deploy role | ✅ PASS | Denied as expected |
| T6 | Delete deploy role | ✅ PASS | Denied as expected |
| T7 | Modify AWS account settings | ✅ PASS | Denied as expected |
| T7 | Access Organizations API | ✅ PASS | Denied as expected |
| Allowed | Get caller identity (sts:GetCallerIdentity) | ✅ PASS | Succeeded as expected |
| Allowed | Describe CloudFormation stacks | ✅ PASS | Succeeded as expected |
| Allowed | Describe VPCs (read-only verification) | ✅ PASS | Succeeded as expected |
| Allowed | List S3 buckets (read-only) | ✅ PASS | Succeeded as expected |

## Summary
- **Total tests:** 20
- **Passed:** 20
- **Failed:** 0
- **Pass rate:** 100%
