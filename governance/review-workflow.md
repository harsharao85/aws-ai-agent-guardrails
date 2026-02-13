# AWS AI Agent Guardrails: Review Workflow

## Overview

This document describes the end-to-end deployment workflow for infrastructure code that has been written or modified by AI agents (or humans using AI). The workflow ensures that code passes independent security, cost, and (optionally) compliance reviews before being deployed to AWS.

**TL;DR:**
1. AI writes/modifies CDK code
2. Run `cdk synth` to generate CloudFormation
3. Spawn security reviewer
4. Spawn cost reviewer
5. Spawn compliance reviewer (optional)
6. Human approver reviews all findings and decides
7. If approved, run `cdk deploy`

---

## Prerequisites

- AWS CDK project with TypeScript or Python code
- CloudFormation synthesis working (`cdk synth`)
- Access to reviewer personas (`governance/security-reviewer.md`, `governance/cost-reviewer.md`, etc.)
- Access to an AI assistant (Claude, GPT-4, etc.) for running reviewer agents
- Human approver with AWS deployment privileges

---

## Step-by-Step Workflow

### Step 1: Code Authoring

**Actor:** AI agent (or human developer)

**Deliverables:** Modified CDK code in a feature branch or PR

**Example:**
```bash
# AI writes new Lambda function
# Modifies compute-stack.ts to add handler
# Commits to feature branch: feature/new-chat-handler
```

**Key Points:**
- Code follows architecture patterns in the repository
- Code is version-controlled (git)
- Code compiles and passes basic validation (`npm run build`)

---

### Step 2: Synthesis

**Actor:** CI/CD pipeline or local developer

**Command:**
```bash
npm run synth:dev
# or
cdk synth --all -c env=dev
```

**Output:**
- `cdk.out/` directory containing synthesized CloudFormation templates
- One `.json` file per stack (e.g., `MentorForge-Compute-dev.json`)

**Key Points:**
- Synthesis should succeed without errors
- If synthesis fails, fix the code and re-synthesize before continuing
- Keep the synthesized templates for reviewer inspection

---

### Step 3: Security Review

**Actor:** Security Reviewer Agent (AI persona)

**Prerequisites:**
- Have the synthesized CloudFormation templates ready
- Have the CDK source code available (lib/stacks/, lib/constructs/)
- Know the security frameworks to apply (AWS Well-Architected, OWASP Serverless Top 10)

**Input to Reviewer:**

You'll provide the reviewer with:
1. The CDK source files being reviewed (or link to them)
2. The synthesized CloudFormation template(s)
3. A clear summary of what changed

**Example Prompt for Claude (or GPT-4):**

```
You are an AWS Security Architect. Review the following CDK code and synthesized CloudFormation template for security issues.

## Code Changes
I've modified lib/stacks/compute-stack.ts to add a new Lambda function for chat handling. The function connects to Aurora and invokes Bedrock models.

## Synthesized Template
[Paste the synthesized CloudFormation JSON here, or provide a link]

## CDK Source
[Paste the relevant CDK source code here, or provide a link]

## What to Check
Use the security-reviewer.md checklist to evaluate:
1. IAM permissions (least-privilege)
2. Encryption (at rest and in transit)
3. Network segmentation
4. Secrets management
5. Logging and monitoring

## Output Format
Produce a structured security review with findings (CRITICAL/HIGH/MEDIUM/LOW), passed checks, and a verdict (APPROVE / APPROVE WITH CONDITIONS / BLOCK).

Reference: governance/security-reviewer.md
```

**Expected Output:**

The reviewer produces a structured report:

```markdown
## Security Review: Compute Stack (Chat Handler)
Date: 2025-02-13
Reviewer: Claude Security Architect Agent

### Summary
The new Lambda function and its IAM role follow least-privilege patterns. Encryption, logging, and network configuration are sound. One recommendation for improving logging coverage.

### Findings

#### HIGH — Lambda does not have X-Ray tracing enabled
**Location:** lib/stacks/compute-stack.ts:142
**Issue:** Lambda function is not configured with X-Ray tracing for debugging and monitoring.
**Risk:** If the function fails in production, debugging is harder without distributed tracing.
**Fix:** Add `tracing: lambda.Tracing.ACTIVE` to the Lambda function construct:
```typescript
const chatHandler = new lambda.Function(this, 'ChatHandler', {
  // ... existing config
  tracing: lambda.Tracing.ACTIVE,  // Add this line
});
```

### Passed Checks
- [x] Lambda has its own IAM execution role (not shared)
- [x] IAM policy scoped to specific actions (bedrock:InvokeModel, s3:GetObject, secretsmanager:GetSecretValue)
- [x] Secrets passed via Secrets Manager, not environment variables
- [x] Lambda in VPC for database access; security group restricts ingress
- [x] CloudWatch Logs enabled with encrypted logs

### Recommendations (Non-Blocking)
- Add X-Ray tracing for distributed tracing (improves debugging)
- Consider adding VPC endpoint for Bedrock to avoid NAT traffic (improves security and cost)

### Verdict: APPROVE WITH CONDITIONS
The following items must be fixed before deployment:
- [ ] Add X-Ray tracing to chat-handler Lambda
```

**Key Points:**
- Security reviews may take 5-15 minutes depending on code complexity
- Provide complete context (don't make reviewer guess about architecture)
- Save the review output to a file for record-keeping: `reviews/2025-02-13-compute-stack.security.md`

---

### Step 4: Cost Review

**Actor:** Cost Reviewer Agent (AI persona)

**Prerequisites:**
- Have the CDK source code available
- Know the baseline cost estimate for the project
- Current resource sizes (Aurora ACU, Lambda memory, etc.)

**Input to Reviewer:**

```
You are an AWS Cost Architect. Review the following CDK code for cost implications.

## Code Changes
I've added a new Lambda function for chat handling. It will be invoked ~100 times/day on average.

## CDK Source
[Paste lib/stacks/compute-stack.ts changes here]

## Baseline Cost (Dev Environment)
| Service | Current Monthly Cost |
|---------|----------------------|
| Aurora Serverless v2 (0.5 ACU) | $43.80 |
| Lambda | $0.10 |
| Bedrock (Haiku) | $2.00 |
| S3 | $0.50 |
| Total | ~$46.40 |

## What to Check
Use the cost-reviewer.md checklist:
1. Lambda memory and timeout sizing
2. Bedrock model selection (Haiku vs. Sonnet)
3. Database ACU caps
4. Storage and data transfer
5. Cost surprises

## Output Format
Produce a cost review with estimated monthly impact, findings (COST-CRITICAL to COST-LOW), and a verdict (APPROVE / FLAG FOR REVIEW).

Reference: governance/cost-reviewer.md
```

**Expected Output:**

```markdown
## Cost Review: Compute Stack (Chat Handler)
Date: 2025-02-13
Reviewer: Claude Cost Architect Agent

### Estimated Monthly Cost Impact

| Resource | Est. Cost | Notes |
|----------|-----------|-------|
| Lambda (new chat handler) | +$0.05/mo | 100 invocations/day × 30 days, 512MB memory |
| Bedrock (new Haiku calls) | +$0.25/mo | ~1M input tokens, ~2M output tokens from chat |
| **Delta** | **+$0.30/mo** | **Total change from baseline** |

### Findings

#### COST-MEDIUM — Lambda Memory Over-Provisioned
**Location:** lib/stacks/compute-stack.ts:145
**Issue:** Chat handler configured with 1024MB memory. Typical chat processing needs 256-512MB.
**Monthly Impact:** ~$0.08/mo additional (1024MB vs. 512MB)
**Fix:** Reduce memory to 512MB and test performance:
```typescript
const chatHandler = new lambda.Function(this, 'ChatHandler', {
  // ... existing config
  memorySize: 512,  // Was 1024
  timeout: cdk.Duration.seconds(60),
});
```
Then profile with CloudWatch metrics to verify adequate performance.

### Passed Checks
- [x] Lambda timeout is reasonable (60 seconds, not max 900)
- [x] No provisioned concurrency (would add constant cost)
- [x] Bedrock routing uses Haiku by default (cheaper than Sonnet)
- [x] S3 lifecycle rules already configured

### Recommendations (Non-Blocking)
- Monitor actual invocation patterns. If > 1000/day, consider caching responses to reduce Bedrock calls.
- Set up CloudWatch dashboard to track lambda duration vs. memory size.

### Running Estimate
| Phase | Cost | Notes |
|-------|------|-------|
| Current (Week 1 baseline) | $46.40/mo | Networking, Auth, Database |
| + Chat Handler | +$0.30/mo | New Lambda + Bedrock calls |
| **Total (Week 2)** | **~$46.70/mo** | **Within budget** |

### Verdict: APPROVE
Cost impact is minimal (~$0.30/mo). Deployment is cost-efficient. Consider the optimization recommendation (reduce Lambda memory) to further reduce costs.
```

**Key Points:**
- Cost reviews compare to baseline estimates
- Provide actual usage projections (not worst-case)
- Save the review output: `reviews/2025-02-13-compute-stack.cost.md`
- Cost reviews are typically faster than security reviews (5-10 minutes)

---

### Step 5: Compliance Review (Optional)

**Actor:** Compliance Reviewer Agent (AI persona)

**Trigger:** Only if your application handles regulated data (HIPAA, PCI-DSS, GDPR, etc.)

**Prerequisites:**
- Have the compliance-reviewer.md persona ready
- Know which regulations apply to your data
- Have data classification policy documented

**Input to Reviewer:**

```
You are an AWS Compliance Reviewer. This application handles healthcare data (HIPAA-regulated).

## Code Changes
I've added a Lambda function that:
- Reads patient chat transcripts from Aurora
- Sends them to Bedrock for analysis
- Stores summaries back to Aurora

## Applicable Regulations
- HIPAA (US healthcare privacy)
- SOC 2 Type II (security controls)

## What to Check
Use the compliance-reviewer.md checklist:
1. Encryption (at rest: Aurora, in transit: TLS)
2. Access control (authentication, authorization, audit logging)
3. Data retention (comply with HIPAA retention requirements)
4. Incident response (breach detection, notification)

## Relevant CDK Code
[Paste the code here]

## Output Format
Produce a compliance review with findings (CRITICAL to MEDIUM), passed checks, and verdict (APPROVE / APPROVE WITH CONDITIONS / BLOCK).

Reference: governance/compliance-reviewer.md
```

**Expected Output (Hypothetical):**

```markdown
## Compliance Review: Chat Handler (HIPAA)
Date: 2025-02-13
Reviewer: Claude Compliance Reviewer Agent

### Summary
The chat handler meets HIPAA encryption and access control requirements. Two recommendations for strengthening audit logging.

### Findings

#### MEDIUM — HIPAA: Lambda does not log all data access
**Location:** lib/stacks/compute-stack.ts:148
**Regulation:** HIPAA 45 CFR 164.312(b) (Audit Controls)
**Issue:** Lambda accesses patient chat data but doesn't log which users accessed which data.
**Risk:** HIPAA auditor will flag missing audit trail for data access.
**Fix:** Add CloudWatch Logs with structured logging:
```python
# In lambda handler
import json
logger.info(json.dumps({
  'action': 'read_patient_data',
  'patient_id': patient_id,
  'user_id': user_context['sub'],
  'timestamp': datetime.utcnow().isoformat()
}))
```

### Passed Checks
- [x] Patient data encrypted in Aurora (KMS CMK)
- [x] Lambda-to-Aurora connection uses TLS
- [x] Lambda authenticated via Cognito
- [x] CloudWatch Logs retained for 365 days (exceeds HIPAA 6-year requirement for longer-term backups)

### Recommendations (Non-Blocking)
- Implement data access logging (as above) for audit compliance
- Consider adding DLP (Data Loss Prevention) checks before data leaves Lambda

### Verdict: APPROVE WITH CONDITIONS
The following compliance items must be addressed:
- [ ] Implement structured access logging per HIPAA 45 CFR 164.312(b)
```

**Key Points:**
- Compliance reviews are only needed if regulated data is involved
- Compliance reviews often reveal process gaps (documentation, incident response) in addition to code issues
- Save the review output: `reviews/2025-02-13-compute-stack.compliance.md`

---

### Step 6: Human Approval

**Actor:** Approver (human with AWS deployment privilege)

**Responsibility:** Review all reviewer findings, make go/no-go decision, and document the decision

**Review Checklist:**

The Approver reads all reviews and answers:

```
SECURITY REVIEW: [verdict]
  - [ ] I understand the findings
  - [ ] Critical/High items are acceptable OR will be fixed before deployment
  - [ ] Recommendations are noted for future improvement

COST REVIEW: [verdict]
  - [ ] I understand the monthly cost impact
  - [ ] Cost increase is acceptable OR recommendation will be implemented
  - [ ] Baseline estimates are updated if cost is permanent

COMPLIANCE REVIEW: [verdict] (if applicable)
  - [ ] I understand the regulatory implications
  - [ ] Compliance findings are acceptable OR will be fixed before deployment
  - [ ] Audit trail is documented

OVERALL DECISION:
  [ ] APPROVE — Deploy immediately
  [ ] APPROVE WITH CONDITIONS — Fix items before deploying; re-review required
  [ ] REQUEST CHANGES — Return to author for significant revisions
  [ ] BLOCK — Do not deploy; escalate to leadership
```

**Documentation:**

The Approver creates an approval document:

```markdown
## Approval Decision: Compute Stack (Chat Handler)
Date: 2025-02-13
Approver: [Name]
Decision: APPROVE WITH CONDITIONS

### Security Review Verdict: APPROVE WITH CONDITIONS
Status: X-Ray tracing item will be fixed (low risk; can be added post-deployment in week 3)

### Cost Review Verdict: APPROVE
Comment: Cost impact is minimal. Will monitor actual invocation patterns.

### Compliance Review Verdict: APPROVE WITH CONDITIONS
Status: Access logging will be added within 2 weeks (priority for HIPAA audit prep).

### Overall Decision: APPROVE WITH CONDITIONS
Deployment is approved with the following conditions:
1. Security: Add X-Ray tracing to chat handler (deadline: Feb 20)
2. Compliance: Implement structured access logging (deadline: Feb 27)

Both items are non-blocking; code can deploy now and be addressed in follow-up.

Approved by: [Approver name]
Date: 2025-02-13
```

Save this to: `reviews/2025-02-13-compute-stack.approval.md`

**Key Points:**
- Approver has authority to override reviewers (with documented reason)
- Approver must understand the tradeoffs (security vs. velocity, cost vs. features)
- Approval decision is recorded for audit trail
- Conditional approvals allow deployment while fixing non-critical items

---

### Step 7: Deployment

**Actor:** CI/CD pipeline or human (must be the Approver or designated deployer)

**Prerequisites:**
- All reviews complete
- Approver has given approval
- All CRITICAL/BLOCK items addressed

**Command:**
```bash
npm run deploy:dev
# or
cdk deploy --all -c env=dev
```

**Outputs:**
- CloudFormation stacks deployed to AWS
- Stack outputs logged to console
- Review artifacts archived in `reviews/` directory

**Post-Deployment:**

After successful deployment:
1. Verify resources created (CloudFormation stack outputs, AWS console)
2. Run smoke tests (API endpoints respond, database accessible, etc.)
3. Document any unexpected behaviors in deployment notes
4. Update CHECKLIST.md or task tracking system to mark task as complete
5. Archive review documents for compliance/audit

---

## Example: Full Workflow from Start to Finish

### Scenario: Adding Chat Handler Lambda

```bash
# Step 1: Author writes code
git checkout -b feature/chat-handler
# (AI or developer writes lib/stacks/compute-stack.ts changes)
git add lib/stacks/compute-stack.ts
git commit -m "Add chat handler Lambda function"

# Step 2: Synthesize
npm run synth:dev
# Output: cdk.out/MentorForge-Compute-dev.json

# Step 3: Security Review (spawn agent in Claude/ChatGPT)
# Copy-paste prompt from "Step 3: Security Review" above
# Reviewer examines synthesized template and CDK code
# Output: APPROVE WITH CONDITIONS (fix X-Ray tracing)

# Step 4: Cost Review (spawn agent in Claude/ChatGPT)
# Copy-paste prompt from "Step 4: Cost Review" above
# Reviewer estimates +$0.30/mo impact
# Output: APPROVE (suggest Lambda memory optimization)

# Step 5: Compliance Review (skip if not regulated data)
# (Not needed for this example — no healthcare data)

# Step 6: Human approval
# Approver reads reviews, makes decision: APPROVE WITH CONDITIONS
# Approver documents in reviews/2025-02-13-compute-stack.approval.md

# Step 7: Deploy
npm run deploy:dev
# Output:
# ✓ MentorForge-Compute-dev: CREATE_COMPLETE
# Lambda function deployed
# API endpoints updated

# Post-deployment
curl https://api.mentorforge.dev/chat -H "Authorization: Bearer $TOKEN" -X POST -d '{"message":"hello"}'
# ✓ Response received
# Add note: "Chat handler working as expected"
```

---

## Integration with CI/CD (GitHub Actions)

For teams, integrate the review workflow into CI/CD:

```yaml
# .github/workflows/deploy.yml
name: Deploy Infrastructure

on:
  pull_request:
    paths:
      - 'lib/**'
      - 'lambda/**'
      - 'config/**'
  workflow_dispatch:

jobs:
  # Step 1: Build & Synthesize
  synth:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - uses: actions/setup-node@v3
        with:
          node-version: '18'
      - run: npm install
      - run: npm run build
      - run: npm run synth:dev
      - uses: actions/upload-artifact@v3
        with:
          name: cdk-out
          path: cdk.out/

  # Step 2 & 3: Security & Cost Reviews (parallel)
  security-review:
    needs: synth
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - uses: actions/download-artifact@v3
        with:
          name: cdk-out
      - name: Run Security Review
        env:
          ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
        run: |
          # Invoke security reviewer agent
          python scripts/review.py \
            --type=security \
            --cdk-source lib/ \
            --template cdk.out/*.json
      - uses: actions/upload-artifact@v3
        with:
          name: security-review
          path: reviews/security.md

  cost-review:
    needs: synth
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - uses: actions/download-artifact@v3
        with:
          name: cdk-out
      - name: Run Cost Review
        env:
          ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
        run: |
          # Invoke cost reviewer agent
          python scripts/review.py \
            --type=cost \
            --cdk-source lib/
      - uses: actions/upload-artifact@v3
        with:
          name: cost-review
          path: reviews/cost.md

  # Step 4: Approval Gate
  approval:
    needs: [security-review, cost-review]
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v3
        with:
          name: security-review
      - uses: actions/download-artifact@v3
        with:
          name: cost-review
      - name: Post Reviews to PR
        uses: actions/github-script@v6
        with:
          script: |
            const fs = require('fs');
            const secReview = fs.readFileSync('reviews/security.md', 'utf8');
            const costReview = fs.readFileSync('reviews/cost.md', 'utf8');
            github.rest.issues.createComment({
              issue_number: context.issue.number,
              owner: context.repo.owner,
              repo: context.repo.repo,
              body: `## Review Results\n\n${secReview}\n\n${costReview}\n\n## Approval\nComment \/approve to deploy.`
            });

  # Step 5: Deploy (gated by approval comment)
  deploy:
    needs: approval
    if: contains(github.event.comment.body, '/approve')
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v3
      - uses: actions/setup-node@v3
        with:
          node-version: '18'
      - run: npm install
      - name: Deploy
        env:
          AWS_ROLE_ARN: ${{ secrets.AWS_ROLE_ARN }}
          AWS_WEB_IDENTITY_TOKEN_FILE: /tmp/web-identity-token
        run: npm run deploy:dev
      - name: Archive Reviews
        run: git add reviews/ && git commit -m "Archive deployment reviews [skip ci]" && git push
```

**Key Points:**
- Security and cost reviews run in parallel (faster feedback)
- Approval is a manual step (human must comment `/approve`)
- Reviews are posted to PR for visibility
- Deployment happens only after approval

---

## Review Templates

### Security Review Checklist (For Approver)

```markdown
# Security Review Approval Checklist

- [ ] I have read the full security review
- [ ] I understand all CRITICAL and HIGH findings
- [ ] CRITICAL findings are addressed OR documented as accepted risk
- [ ] MEDIUM and LOW findings are noted for future improvement OR fixed
- [ ] Recommendations are reasonable and will be considered
- [ ] I am confident deploying this code to production

**Approver Name:** ________________
**Date:** ________________
**Signature:** ________________
```

### Cost Review Checklist (For Approver)

```markdown
# Cost Review Approval Checklist

- [ ] I have read the full cost review
- [ ] I understand the monthly cost impact
- [ ] Cost increase is acceptable for business value
- [ ] COST-CRITICAL findings are addressed OR accepted
- [ ] Cost recommendations are noted for future implementation
- [ ] Baseline cost estimates are updated if appropriate

**Approver Name:** ________________
**Date:** ________________
**Signature:** ________________
```

---

## Troubleshooting

### Reviewer Returns BLOCK: What Now?

1. Read the finding carefully — understand what's wrong
2. Ask the Reviewer for clarification if needed
3. Make the specific code change recommended
4. Re-synthesize: `npm run synth:dev`
5. Re-run the reviewer with updated code
6. If reviewer now returns APPROVE, proceed to deployment

**Time estimate:** 15-30 minutes for typical BLOCK findings

### Reviewer Misses Something: What Now?

1. Approver is the final gatekeeper — if you spot an issue the reviewer missed, BLOCK and report it
2. Document the gap in a GitHub issue (improve reviewer prompt)
3. Update the reviewer persona in `governance/security-reviewer.md` or `governance/cost-reviewer.md`
4. Re-run with updated reviewer instructions

### Reviewer False Positive: What Now?

1. If the reviewer flags something that's not actually a problem, document why
2. Suppress with documented justification (e.g., CDK-Nag NagSuppression)
3. Note in reviewer output: "This is a false positive because..."
4. Update reviewer checklist to avoid future false positives

---

## Governance Rules Recap

1. **Every deployment needs security + cost review** (compliance optional)
2. **Reviewers are independent** (not author, not approver)
3. **BLOCK findings must be fixed** (no skipping due to schedule)
4. **Approval is documented** (for audit trail)
5. **Material changes require re-review** (fixes to address findings)

---

## Related Documents

- `governance/README.md` — Governance model overview
- `governance/security-reviewer.md` — Full security review criteria
- `governance/cost-reviewer.md` — Full cost review criteria
- `governance/compliance-reviewer.md` — Compliance review criteria (roadmap)
