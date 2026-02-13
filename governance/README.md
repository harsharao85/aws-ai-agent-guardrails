# AWS AI Agent Guardrails: Governance Framework

## Overview

The governance framework in this directory implements a **maker-checker model** for AI-assisted infrastructure automation. It ensures that code written by AI agents (or humans using AI tools) is reviewed by independent human judgment before deployment to AWS.

### What Is the Maker-Checker Model?

The maker-checker pattern is a separation of duties from financial audit and compliance frameworks, adapted for infrastructure-as-code:

- **Maker (Author)**: The AI agent or developer writes infrastructure code (CDK, CloudFormation, Terraform, etc.)
- **Reviewer 1 (Security)**: An independent reviewer checks for security risks — misconfigurations, over-permissions, exposed secrets, etc.
- **Reviewer 2 (Cost)**: An independent reviewer checks for cost surprises — oversized resources, missing cleanup, expensive architectural choices
- **Reviewer 3 (Compliance)**: *[Roadmap]* An independent reviewer checks for regulatory alignment (HIPAA, SOC 2, PCI-DSS, FedRAMP, etc.)
- **Approver (Human)**: A human decision-maker reviews all findings and makes the final go/no-go deployment decision

No single person/system can approve and deploy — reviewers must be independent of the author.

### Four Governance Roles

#### 1. Author (AI Agent or Developer)
Writes infrastructure code using CDK/CloudFormation/Terraform. Responsibilities:
- Write code following the architecture patterns in this repo
- Run `cdk synth` to generate templates
- Submit for review before deployment
- Address reviewer findings and re-submit if needed
- Does NOT have direct AWS deployment privileges

**Tools:** CDK, Terraform, CloudFormation, IDE, Git

#### 2. Security Reviewer
Reviews code for security risks using the **AWS Well-Architected Security Pillar** and **OWASP Serverless Top 10** frameworks.
- Checks IAM policies, encryption, network segmentation, secret management, authentication/authorization
- Produces a structured security review with CRITICAL/HIGH/MEDIUM/LOW findings
- Can APPROVE, APPROVE WITH CONDITIONS, or BLOCK deployments
- Independent of the author

**Tool:** `governance/security-reviewer.md` (AI agent persona)

#### 3. Cost Reviewer
Reviews code for cost efficiency and budgeting. Responsibilities:
- Estimates monthly cost impact of infrastructure changes
- Checks for cost surprises: oversized resources, missing lifecycle rules, expensive design choices
- Identifies cost optimization opportunities
- Produces a structured cost review with COST-CRITICAL through COST-LOW findings
- Can APPROVE or FLAG FOR REVIEW
- Independent of the author

**Tool:** `governance/cost-reviewer.md` (AI agent persona)

#### 4. Compliance Reviewer (Roadmap)
Reviews code for regulatory alignment. Responsibilities:
- Checks against customer data regulations (HIPAA, PCI-DSS, SOC 2, FedRAMP)
- Verifies encryption standards, audit logging, data residency, retention policies
- Produces a structured compliance review
- Can APPROVE, APPROVE WITH CONDITIONS, or BLOCK deployments
- Independent of the author

**Tool:** `governance/compliance-reviewer.md` (AI agent persona — not yet implemented)

#### 5. Approver (Human)
The final decision-maker. Responsibilities:
- Reviews all reviewer findings
- Understands the tradeoffs (security vs. feature velocity, cost vs. reliability, etc.)
- Makes the final go/no-go decision
- Has authority to override reviewers (with documented justification)
- Has AWS deployment privileges

**Must be a human.** This is the separation of duties that prevents rubber-stamping by another AI.

---

## Mapping to Enterprise Change Management

This governance model aligns with industry standards for infrastructure change management:

### SOX (Sarbanes-Oxley) Compliance
- **Segregation of duties**: No single person authors and approves changes
- **Audit trail**: All reviews are documented with dates, findings, and verdicts
- **Risk assessment**: Security and cost reviews serve as formal risk assessments
- **Approval gates**: Deployment is blocked until all reviews pass

### ITIL Change Management
- **Initiation**: Author submits code for review
- **Assessment**: Security, Cost, and Compliance reviewers assess risk
- **Approval**: Change advisory board (human approver) makes go/no-go
- **Implementation**: Only after approval, code is deployed
- **Closure**: Review findings are documented and stored for audit

### ISO 27001 Information Security Management
- **Principle of least privilege**: Reviewers have read-only access to code; only approver can deploy
- **Documented procedures**: All review criteria are written down and version-controlled
- **Evidence of control**: Review output is logged and auditable

---

## Governance Rules

### Rule 1: No Deployment Without Review
No infrastructure code is deployed to AWS without passing:
- [ ] Security review (verdict: APPROVE or APPROVE WITH CONDITIONS)
- [ ] Cost review (verdict: APPROVE or FLAG FOR REVIEW accepted)

Exceptions require a documented justification from the Approver.

### Rule 2: Independent Reviewers
- Security Reviewer CANNOT be the Author or Approver
- Cost Reviewer CANNOT be the Author or Approver
- Approver CANNOT be the Author
- (Compliance Reviewer, when available, also independent)

In small teams: Different people assume different roles per deployment.

### Rule 3: Blocking Findings Must Be Fixed
If a reviewer returns a BLOCK or COST-CRITICAL verdict:
- The Author must address the finding
- The code must be re-reviewed before deployment
- No skipping reviews due to schedule pressure

### Rule 4: Documentation and Audit Trail
All reviews are committed to git (stored in a `reviews/` directory per deployment):
```
reviews/
├── 2025-02-13-auth-stack-v1.security.md
├── 2025-02-13-auth-stack-v1.cost.md
└── 2025-02-13-auth-stack-v1.approval.md (human signature)
```

### Rule 5: Re-Review on Material Changes
If the Author makes changes to address reviewer feedback:
- Material changes (logic, scope, permissions) require a full re-review
- Trivial changes (formatting, comments) may not require re-review (reviewer's judgment)

---

## Governance Workflow

### Step 1: Code Authoring
Author writes CDK/CloudFormation code following the architecture patterns.

### Step 2: Synthesis
Author runs `cdk synth` (or `terraform plan`) to generate the deployment template.

### Step 3: Security Review
Security Reviewer inspects code and synthesized template using `governance/security-reviewer.md`:
- Apply the AWS Well-Architected Security Pillar checklist
- Apply the OWASP Serverless Top 10
- Check IAM, encryption, network segmentation, auth, monitoring
- Produce a structured review with findings and verdict

### Step 4: Cost Review
Cost Reviewer inspects code using `governance/cost-reviewer.md`:
- Estimate monthly cost impact
- Check for cost surprises and optimization opportunities
- Produce a structured review with findings and verdict

### Step 5: Compliance Review (Roadmap)
Compliance Reviewer inspects code using `governance/compliance-reviewer.md`:
- Check against customer data regulations
- Verify encryption, audit logging, data residency
- Produce a structured review with findings and verdict

### Step 6: Human Approval
Approver reviews all reviewer findings and makes a decision:
- **APPROVE**: All reviewers approve; deploy immediately
- **APPROVE WITH CONDITIONS**: Fix specific findings, then re-review
- **REQUEST CHANGES**: Material concerns; author must revise significantly
- **BLOCK**: Critical issue; do not deploy

### Step 7: Deployment
Only if Approver says APPROVE, deploy via `cdk deploy` (or `terraform apply`).

---

## Adding Custom Reviewers

The governance framework is extensible. To add a new reviewer:

1. Create a new `.md` file in `governance/` following the structure:
   ```
   # Agent: [Role Name]

   ## Role
   [Description of what this reviewer checks]

   ## Context
   [Brief description of the system being reviewed]

   ## Frameworks/Standards
   [The criteria/checklists used in reviews]

   ## Review Checklist
   - [ ] Item 1
   - [ ] Item 2
   ...

   ## Review Output Format
   [Template for review findings]

   ## Review Triggers
   [When this reviewer should be invoked]

   ## Escalation Protocol
   [What to do if a CRITICAL/BLOCK finding is identified]
   ```

2. Update `review-workflow.md` to include the new reviewer step

3. Update this README with the new role in the "Four Governance Roles" section

4. Example reviewers to consider:
   - **Accessibility Reviewer**: WCAG 2.1 compliance for web frontends
   - **Performance Reviewer**: Latency, throughput, scalability targets
   - **Data Governance Reviewer**: Privacy, GDPR, data classification, retention
   - **Resilience Reviewer**: Disaster recovery, failover, backup strategies
   - **Operational Reviewer**: Runbooks, monitoring, alerting, on-call coverage

---

## Governance as Documentation

These review artifacts also serve as **living documentation** of architectural decisions:

- **Security reviews** document all security assumptions and tradeoffs
- **Cost reviews** document the cost model and optimization history
- **Compliance reviews** document regulatory alignment per environment
- **Approval decisions** document why certain risks were accepted

This creates an audit trail that answers: *"Why did we design it this way? What risks did we consider? Who approved this?"*

---

## Integration with CI/CD

In a team environment, integrate governance into the deployment pipeline:

```yaml
# .github/workflows/deploy.yml
jobs:
  synthesize:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - run: npm run synth:dev
      - uses: actions/upload-artifact@v3
        with:
          name: cdk-out
          path: cdk.out/

  security-review:
    needs: synthesize
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v3
        with:
          name: cdk-out
      - run: invoke-security-reviewer cdk.out/*.json
      - uses: actions/upload-artifact@v3
        with:
          name: security-review
          path: reviews/security.md

  cost-review:
    needs: synthesize
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v3
        with:
          name: cdk-out
      - run: invoke-cost-reviewer lib/
      - uses: actions/upload-artifact@v3
        with:
          name: cost-review
          path: reviews/cost.md

  approval-gate:
    needs: [security-review, cost-review]
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo "Security review: $(cat reviews/security.md | grep Verdict)"
          echo "Cost review: $(cat reviews/cost.md | grep Verdict)"
          echo "Waiting for human approval via PR comment: /approve"

  deploy:
    needs: approval-gate
    if: github.event.comment.body == '/approve'
    runs-on: ubuntu-latest
    steps:
      - run: npm run deploy:dev
```

---

## Glossary

| Term | Definition |
|------|-----------|
| **Author** | AI agent or developer writing infrastructure code |
| **Maker-Checker** | A separation of duties pattern where the person/system that creates a change cannot also approve it |
| **Reviewer** | Independent evaluator of code (Security, Cost, Compliance) |
| **Approver** | Human decision-maker with authority to deploy |
| **BLOCK** | A reviewer verdict that prevents deployment until the issue is fixed |
| **APPROVE** | A reviewer verdict that permits deployment |
| **Verdict** | The final judgment of a reviewer (APPROVE, BLOCK, etc.) |
| **Governance** | The set of policies, processes, and controls that ensure safe, compliant infrastructure |

---

## Further Reading

- [AWS Well-Architected Framework](https://docs.aws.amazon.com/wellarchitected/latest/userguide/workloads.html)
- [OWASP Serverless Top 10](https://owasp.org/www-project-serverless-top-10/)
- [CDK-Nag: Integrated Security and Compliance Checks](https://github.com/aws-samples/cdk-nag)
- [AWS Cloud Adoption Framework: Governance](https://aws.amazon.com/cloud-adoption-framework/)
- [SOX Compliance for Cloud Infrastructure](https://aws.amazon.com/compliance/sox/)
- [ITIL 4 Change Management](https://www.axelos.com/certifications/itil-certifications)
