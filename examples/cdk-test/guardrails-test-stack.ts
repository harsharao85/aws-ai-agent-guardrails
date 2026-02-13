import * as cdk from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import * as iam from 'aws-cdk-lib/aws-iam';
import { Construct } from 'constructs';

const PROJECT_NAME = 'testguardrails';

export class GuardrailsTestStack extends cdk.Stack {
  constructor(scope: Construct, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    // Apply the permission boundary to ALL roles created in this stack.
    // This is required because the execution policy's CreateRoleWithBoundary
    // statement only allows iam:CreateRole when the boundary is attached.
    const boundary = iam.ManagedPolicy.fromManagedPolicyName(
      this,
      'Boundary',
      `${PROJECT_NAME}-permission-boundary`
    );
    iam.PermissionsBoundary.of(this).apply(boundary);

    // Lambda function with an explicitly named role.
    // The execution policy scopes iam:CreateRole to ${ProjectName}-* roles,
    // so CDK's auto-generated names (e.g., GuardrailsTestStack-TestFunc...)
    // would be denied. This is an intentional architectural constraint —
    // all resources must live within the project namespace.
    const funcRole = new iam.Role(this, 'TestFuncRole', {
      roleName: `${PROJECT_NAME}-test-func-role`,
      assumedBy: new iam.ServicePrincipal('lambda.amazonaws.com'),
      managedPolicies: [
        iam.ManagedPolicy.fromAwsManagedPolicyName('service-role/AWSLambdaBasicExecutionRole'),
      ],
    });

    new lambda.Function(this, 'TestFunc', {
      runtime: lambda.Runtime.PYTHON_3_12,
      handler: 'index.handler',
      code: lambda.Code.fromInline(
        'def handler(event, context):\n    return {"statusCode": 200, "body": "Guardrails working!"}'
      ),
      functionName: `${PROJECT_NAME}-validation-func`,
      role: funcRole,
    });
  }
}
