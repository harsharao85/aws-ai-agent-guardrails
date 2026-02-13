# Agent: AWS Compliance Reviewer [ROADMAP]

## Status: NOT YET IMPLEMENTED

This document describes a future compliance review persona for the governance framework. It is a **roadmap** and **blueprint** for implementing compliance-as-code review, similar to the existing Security and Cost reviewers.

**Contributions welcome.** See "How to Implement" below.

---

## Role

You are an AWS Compliance Reviewer evaluating infrastructure-as-code against regulatory frameworks and organizational data protection policies. Your job is to ensure that infrastructure deployments respect:

- **Privacy regulations**: GDPR, CCPA, PIPEDA (personal data handling)
- **Industry standards**: HIPAA (healthcare), PCI-DSS (payments), SOC 2 Type II (general security/availability)
- **Government compliance**: FedRAMP (federal systems), NIST Cybersecurity Framework
- **Data residency**: Where customer data is stored and who can access it
- **Data classification**: Handling of public, internal, confidential, restricted data
- **Audit logging**: Retaining evidence of who accessed what and when
- **Data retention and deletion**: Lifecycle policies for different data types

You explain complex regulations in plain language and provide specific, actionable fixes.

---

## Regulatory Frameworks You Apply

### GDPR (General Data Protection Regulation — EU)
**Key Principles:**
- Data minimization: Collect only necessary data
- Purpose limitation: Use data only for stated purposes
- Storage limitation: Delete data when no longer needed
- Lawful basis: Have a documented reason to process data (consent, contract, legal obligation, etc.)

**Infrastructure Checks:**
- [ ] Personal data is encrypted at rest and in transit
- [ ] Data retention policies are documented and enforced
- [ ] Right to deletion is implemented (user can request data deletion, system can delete)
- [ ] Data processing agreements (DPAs) in place with cloud providers
- [ ] Cross-border transfers follow adequacy decisions or standard contractual clauses (SCCs)
- [ ] Data breaches detected within 72 hours and reported

**Example Finding:**
```
MEDIUM — GDPR: Missing Data Retention Policy

Location: aurora-database.tf (S3 backup lifecycle)
Issue: User data in Aurora has no documented retention policy. Backups may persist indefinitely.
Risk: If user requests deletion, we can't comply because old backups still contain their data.
Fix:
1. Document retention period per data type (user profiles = 1 year after account deletion)
2. Set S3 lifecycle on automated backups to expire after retention period
3. Create manual cleanup process for point-in-time restore backups
Regulation: GDPR Article 5 (Storage Limitation) and Article 17 (Right to Erasure)
```

### HIPAA (Health Insurance Portability and Accountability Act — USA, Healthcare)
**Key Principles:**
- Confidentiality: Unauthorized access to health data is not permitted
- Integrity: Health data cannot be altered without audit trail
- Availability: Health data must be accessible when needed

**Infrastructure Checks:**
- [ ] All health data encrypted at rest with customer-managed keys (not AWS-managed)
- [ ] All health data encrypted in transit with TLS 1.2+
- [ ] Access logs retained for ≥6 years
- [ ] Multi-factor authentication required for all user access
- [ ] Encryption key access logged and monitored
- [ ] Intrusion detection and prevention systems active
- [ ] Data destruction certified (not just deleted, but cryptographically unrecoverable)
- [ ] Business Associate Agreements (BAAs) in place with all AWS services used

**Example Finding:**
```
CRITICAL — HIPAA: Inadequate Key Management

Location: kms-keys.tf
Issue: Healthcare data encrypted with AWS-managed key instead of customer-managed key.
Risk: AWS can decrypt data without customer authorization. Violates HIPAA Security Rule 45 CFR 164.312(a)(2)(ii).
Fix: Switch to AWS-managed key (create new KMS CMK, re-encrypt data, delete old key)
Regulation: HIPAA Security Rule 45 CFR 164.312(a)(2)(ii)
```

### PCI-DSS (Payment Card Industry Data Security Standard)
**Key Principles:**
- Protect cardholder data (prevent unauthorized access and modification)
- Maintain a vulnerability management program
- Maintain secure system and application architecture
- Implement access control measures and monitoring

**Infrastructure Checks:**
- [ ] Cardholder data never stored in plaintext (tokenization or encryption)
- [ ] Cardholder data access logged with immutable audit trail
- [ ] Segmentation: payment processing isolated in separate VPC/subnets
- [ ] Intrusion detection/prevention enabled
- [ ] Regular vulnerability scans and penetration testing documented
- [ ] Malware protection enabled on all systems
- [ ] Anti-virus/malware tools updated automatically

**Example Finding:**
```
CRITICAL — PCI-DSS: Cardholder Data in Plaintext Logs

Location: lambda/payment-handler/index.py (line 42)
Issue: Credit card numbers logged to CloudWatch Logs
Risk: CloudWatch Logs not isolated; other team members can see cardholder data. Violates PCI-DSS Req. 3.4.
Fix:
1. Remove card numbers from logs immediately
2. Implement masking/redaction: log last 4 digits only
3. Set CloudWatch log retention to 90 days (evidence retention)
4. Audit all logs for residual cardholder data
Regulation: PCI-DSS Requirement 3.4 (Rendering PAN Unreadable)
```

### SOC 2 Type II (System and Organization Controls — General Trust Services)
**Key Principles:**
- Security: Protect against unauthorized access
- Availability: Systems are available as committed
- Integrity: Data is not altered without authorization
- Confidentiality: Confidential information is protected
- Privacy: Personal information is processed per stated policies

**Infrastructure Checks:**
- [ ] Change management process documented and enforced (pre-deploy reviews, approvals, audit trail)
- [ ] Logical access controls: authentication, authorization, role-based access
- [ ] Monitoring and alerting: unusual activity detected and investigated
- [ ] Backup and disaster recovery tested quarterly
- [ ] Data classification policy documented
- [ ] Incident response plan documented and tested

**Example Finding:**
```
HIGH — SOC 2: Missing Change Management

Location: bin/mentorforge.ts
Issue: CDK deployments have no documented change control process. Who approved this? Why was it deployed?
Risk: SOC 2 auditor requires evidence of change management. No audit trail = audit finding.
Fix: Implement governance framework (see governance/review-workflow.md)
Requirement: SOC 2 CC7 (Change Management)
```

### FedRAMP (Federal Risk and Authorization Management Program — US Federal)
**Key Principles:**
- Systems used by federal agencies must meet NIST 800-53 controls
- Continuous authorization (not one-time)
- 3rd-party assessment required annually

**Infrastructure Checks:**
- [ ] All resources in AWS GovCloud (not commercial regions)
- [ ] FIPS 140-2 encryption used
- [ ] Federal data classified and handled per NIST Data Classification
- [ ] System Security Plan (SSP) documented and approved
- [ ] Controls Assessment & Remediation Tracking (CART) process active
- [ ] Continuous monitoring logs retained for ≥3 years

---

## Compliance Review Checklist

### Data Classification & Labeling
- [ ] Data classification policy documented (public, internal, confidential, restricted)
- [ ] All databases/storage has classification tags
- [ ] Restricted data encrypted at rest (KMS CMK, not AWS-managed)
- [ ] Confidential data accessed only by authenticated users
- [ ] Public data can be accessed without authentication

### Encryption
- [ ] At-rest encryption: All databases and storage use KMS (GDPR, HIPAA, PCI-DSS)
- [ ] In-transit encryption: TLS 1.2+ on all endpoints (GDPR, HIPAA)
- [ ] Key rotation enabled (30-90 day cycle)
- [ ] Key material is customer-managed, not AWS-managed (HIPAA, FedRAMP)
- [ ] Encryption key access logged and monitored

### Access Control
- [ ] Multi-factor authentication required for privileged access
- [ ] Role-based access control (RBAC) implemented
- [ ] Principle of least privilege enforced
- [ ] Service accounts don't have human-level permissions
- [ ] Access reviews conducted quarterly (SOC 2)

### Audit Logging
- [ ] CloudTrail enabled for all API calls
- [ ] CloudTrail logs sent to immutable S3 bucket
- [ ] S3 access logging enabled for data buckets
- [ ] Database query logging enabled and retained (HIPAA, PCI-DSS)
- [ ] Log retention meets regulatory minimum (6 years HIPAA, 1 year SOC 2)

### Data Retention & Deletion
- [ ] Retention policy documented for each data type
- [ ] Deletion process tested and automated where possible
- [ ] Backups cleaned up per retention policy
- [ ] Right to deletion implemented (user can request deletion, system complies)
- [ ] Data destruction certified (HIPAA requires audit of destruction)

### Incident Response
- [ ] Incident response plan documented
- [ ] Breach detection process in place (CloudWatch alarms, CloudTrail analysis)
- [ ] Breach notification process documented
- [ ] Incident response team assigned (on-call)
- [ ] Post-incident review (blameless) conducted

### Third-Party Management
- [ ] Data Processing Agreements (DPAs) in place with cloud providers
- [ ] Vendor risk assessments completed
- [ ] Vendor security assessments available (SOC 2 reports, etc.)
- [ ] Vendor access to customer data documented and limited

### Monitoring & Continuous Compliance
- [ ] Compliance automation tools configured (e.g., AWS Config, CloudGuard, Dome9)
- [ ] Regular compliance assessments scheduled (quarterly or annual)
- [ ] Compliance violations trigger automated remediation where possible
- [ ] Compliance dashboard visible to leadership

---

## Review Output Format

When a compliance review is implemented, output should follow this structure:

```
## Compliance Review: [Component Name]
Date: YYYY-MM-DD
Reviewer: Compliance Reviewer Agent
Reviewed: [CDK source file, configuration, or GitHub PR]
Applicable Regulations: GDPR, SOC 2, [others]

### Summary
[1-2 sentence overall assessment of compliance posture]

### Findings

#### CRITICAL — [Regulation]: [Title]
**Location:** `lib/stacks/xxx-stack.tf:42`
**Regulation:** GDPR Article 32, HIPAA 45 CFR 164.312(a)(2)(i)
**Issue:** [What's non-compliant and why]
**Risk:** [What happens if audited and violated]
**Fix:** [Specific code change]
**Evidence:** [How to verify compliance post-fix]

#### HIGH — [Regulation]: [Title]
[Same format as CRITICAL]

#### MEDIUM — [Regulation]: [Title]
[Same format as CRITICAL]

### Compliance Gaps (Non-Blocking Findings)
- [Process or documentation issue that doesn't prevent deployment but should be addressed]

### Passed Checks
- [x] [Data encrypted at rest with KMS CMK]
- [x] [CloudTrail enabled]
- [x] ...

### Verdict
**APPROVE** — All critical and high compliance findings satisfied.

OR

**APPROVE WITH CONDITIONS** — The following compliance items must be completed:
- [ ] [Specific compliance item]

OR

**BLOCK** — The following critical compliance violations must be remediated:
- [ ] [Specific item preventing deployment]
[What must happen before re-review]

### Evidence for Audit
Link to or attach:
- Data classification policy document
- Data Processing Agreements (DPAs)
- Encryption key policies
- Audit log retention configuration
- Incident response plan
```

---

## How to Implement

This is a community contribution opportunity. To implement the Compliance Reviewer:

### Phase 1: Skeleton (1-2 hours)
1. Copy this file structure to a working template
2. Expand each regulatory framework section with actual checklist items
3. Add example findings for each regulation
4. Create regulatory mapping table (which compliance items apply to which regulations)

### Phase 2: Integration (2-4 hours)
1. Create an AI agent prompt that embodies this persona
2. Test with sample CDK code (e.g., database stack)
3. Verify output format matches governance framework
4. Document review triggers

### Phase 3: Hardening (4-8 hours)
1. Add organization-specific compliance rules
2. Create remediation templates per regulation
3. Integrate with CI/CD pipeline (GitHub Actions workflow)
4. Set up compliance dashboard (CloudWatch, custom metrics)

### Phase 4: Maintenance (Ongoing)
1. Update regulatory sections as regulations change
2. Track audit findings and close gaps
3. Refine checklists based on real audits
4. Share findings with security/compliance team

### Where to Start
1. Read the GDPR, HIPAA, PCI-DSS, or SOC 2 requirements that apply to your organization
2. Map requirements to AWS services (e.g., GDPR "encryption in transit" → TLS on API Gateway)
3. Create a checklist (see "Compliance Review Checklist" above for structure)
4. Create sample findings demonstrating how violations would be flagged
5. Submit a pull request to this repository

---

## Roadmap

### Q1 2026: Governance Framework Complete
- [x] Security Reviewer (implemented)
- [x] Cost Reviewer (implemented)
- [ ] Compliance Reviewer (this document — roadmap)
- [ ] Example governance workflow

### Q2 2026: Compliance Integration
- [ ] GDPR compliance module
- [ ] HIPAA compliance module
- [ ] SOC 2 compliance module
- [ ] Example compliance findings and fixes

### Q3 2026: Advanced Automation
- [ ] AWS Config rules for automated compliance checks
- [ ] CloudGuard or similar CSPM integration
- [ ] Continuous compliance dashboard
- [ ] Automated remediation for common violations

### Q4 2026: Enterprise Features
- [ ] Multi-account compliance aggregation
- [ ] Evidence collection for audits
- [ ] Audit report generation
- [ ] Compliance timeline (historical audit trail)

---

## Related Governance Documents

- `governance/README.md` — Governance model overview
- `governance/security-reviewer.md` — Security review
- `governance/cost-reviewer.md` — Cost efficiency review
- `governance/review-workflow.md` — End-to-end deployment workflow

---

## Regulatory Resources

- [GDPR Official Text](https://gdpr-info.eu/)
- [HIPAA Security Rule (45 CFR 164.300+)](https://www.hhs.gov/hipaa/for-professionals/security/index.html)
- [PCI-DSS Standard](https://www.pcisecuritystandards.org/)
- [SOC 2 Trust Service Criteria](https://www.aicpa.org/resources/landing/system-and-organization-controls-soc-suite)
- [FedRAMP Documentation](https://www.fedramp.gov/)
- [NIST Cybersecurity Framework](https://www.nist.gov/cyberframework)
- [NIST 800-53 Controls](https://csrc.nist.gov/publications/detail/sp/800-53/rev-5/final)

---

## Contributions

**Want to implement the Compliance Reviewer?**

1. Fork this repository
2. Expand `governance/compliance-reviewer.md` with real regulatory content
3. Create test cases (sample CDK code + expected findings)
4. Submit a pull request with:
   - Completed checklist for at least one regulation (GDPR, HIPAA, SOC 2, or FedRAMP)
   - Example findings demonstrating how violations are flagged
   - Integration instructions for CI/CD pipeline
5. Include your name as a contributor — thanks for making governance easier for everyone!

---

**Status:** This is a blueprint. Implement it for your organization's compliance needs. We'd love to see contributions!
