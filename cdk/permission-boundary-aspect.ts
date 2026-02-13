import * as cdk from 'aws-cdk-lib';
import { Aspects, IAspect } from 'aws-cdk-lib';
import { IConstruct } from 'constructs';

/**
 * CDK Aspect that enforces a permission boundary on every IAM role in the construct tree.
 *
 * ## Purpose
 * This Aspect implements a "belt-and-suspenders" approach to permission boundaries,
 * ensuring that all IAM roles created by CDK carry a permission boundary policy,
 * even if the CDK bootstrap is re-run without the `--custom-permissions-boundary` flag.
 *
 * ## Why CfnResource Type Check?
 * This Aspect uses `node instanceof cdk.CfnResource` with a `cfnResourceType` check
 * instead of `instanceof iam.CfnRole`. This is critical because:
 *
 * - **Standard L1 roles:** `iam.CfnRole` is a `CfnResource` with `cfnResourceType === 'AWS::IAM::Role'`
 * - **Custom resource providers:** CDK creates roles for custom resource providers (e.g.,
 *   `Custom::S3AutoDeleteObjectsCustomResourceProvider`) via raw `CfnResource` objects,
 *   NOT via `iam.CfnRole`. Using `instanceof iam.CfnRole` would miss these, causing
 *   `iam:CreateRole` to fail against the `CreateRoleWithBoundary` IAM condition.
 * - **This approach catches all roles** created anywhere in the tree, including hidden ones.
 *
 * ## How to Use
 *
 * ```typescript
 * import { PermissionsBoundaryAspect } from './permission-boundary-aspect';
 *
 * const app = new cdk.App();
 * const boundaryArn = `arn:aws:iam::\${accountId}:policy/my-boundary`;
 * Aspects.of(app).add(new PermissionsBoundaryAspect(boundaryArn));
 *
 * // All IAM roles in all stacks will now carry this boundary automatically
 * ```
 *
 * ## Boundary Policy Structure
 * The boundary should implement a service-envelope strategy with:
 * - Explicit allow list of AWS services the workload may use
 * - Explicit deny guardrails for credential escalation attacks
 * - Explicit deny guardrails for account/org changes
 * - Explicit deny for boundary bypass attempts
 *
 * Example boundary ARN format:
 * `arn:aws:iam::123456789012:policy/MyProject-permission-boundary`
 *
 * ## Integration with Bootstrap
 * When you bootstrap the CDK environment with:
 * ```bash
 * cdk bootstrap aws://123456789012/us-east-1 \
 *   --custom-permissions-boundary /path/to/boundary-policy.json
 * ```
 *
 * The bootstrap process:
 * 1. Creates the boundary policy in your account
 * 2. Attaches it to the CloudFormation execution role
 * 3. Sets up an IAM condition on the CFN execution role requiring all CreateRole calls to include the boundary
 *
 * This Aspect ensures that every role created by `cdk deploy` includes the boundary,
 * satisfying that IAM condition and preventing role creation failures.
 */
export class PermissionsBoundaryAspect implements IAspect {
  private readonly boundaryArn: string;

  /**
   * Create a new PermissionsBoundaryAspect.
   *
   * @param boundaryArn The ARN of the IAM policy to use as the permission boundary.
   *                     Format: `arn:aws:iam::ACCOUNT_ID:policy/POLICY_NAME`
   */
  constructor(boundaryArn: string) {
    this.boundaryArn = boundaryArn;
  }

  /**
   * Visit every construct in the tree and attach the boundary to any IAM roles found.
   *
   * @param node The construct being visited
   */
  public visit(node: IConstruct): void {
    // Check if this construct is a CloudFormation resource and if it's an IAM::Role
    if (node instanceof cdk.CfnResource && node.cfnResourceType === 'AWS::IAM::Role') {
      // Add the PermissionsBoundary property to the role definition
      node.addPropertyOverride('PermissionsBoundary', this.boundaryArn);
    }
  }
}
