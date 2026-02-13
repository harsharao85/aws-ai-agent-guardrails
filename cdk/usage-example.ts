#!/usr/bin/env node

/**
 * Minimal CDK application demonstrating the PermissionsBoundaryAspect.
 *
 * This example shows:
 * - How to import and apply the PermissionsBoundaryAspect to a CDK app
 * - How to construct the boundary ARN from account ID and project name
 * - A simple Lambda function deployment that gets the boundary automatically applied
 * - Integration with cdk-nag AwsSolutionsChecks for security compliance scanning
 *
 * Run with: cdk deploy --context env=dev
 */

import * as cdk from 'aws-cdk-lib';
import { Aspects } from 'aws-cdk-lib';
import * as lambda from 'aws-cdk-lib/aws-lambda';
import { AwsSolutionsChecks } from 'cdk-nag';
import { PermissionsBoundaryAspect } from './permission-boundary-aspect';

// Create the CDK app
const app = new cdk.App();

// Read environment from context (or default to 'dev')
const env = app.node.tryGetContext('env') || 'dev';

// Example configuration
const config = {
  env: env,
  account: process.env.CDK_DEFAULT_ACCOUNT || '123456789012',
  region: process.env.CDK_DEFAULT_REGION || 'us-east-1',
  projectName: 'HelloWorld',
  environment: env,
};

const deployEnv = {
  account: config.account,
  region: config.region,
};

// --- Step 1: Create a simple stack with a Lambda function ---
class LambdaStack extends cdk.Stack {
  constructor(scope: cdk.App, id: string, props?: cdk.StackProps) {
    super(scope, id, props);

    // Create a simple Lambda function
    // This function will automatically have the permission boundary applied
    // by the PermissionsBoundaryAspect aspect (no explicit code needed here)
    new lambda.Function(this, 'HelloWorldFunction', {
      runtime: lambda.Runtime.PYTHON_3_12,
      handler: 'index.handler',
      code: lambda.Code.fromInline(
        'def handler(event, context):\n  return {"statusCode": 200, "body": "Hello World"}'
      ),
      description: 'Simple Lambda function with automatic permission boundary',
    });
  }
}

// --- Step 2: Apply global tags for resource tracking ---
Object.entries({
  Project: config.projectName,
  Environment: config.environment,
  ManagedBy: 'CDK',
}).forEach(([key, value]) => {
  cdk.Tags.of(app).add(key, value);
});

// --- Step 3: Apply the PermissionsBoundaryAspect ---
// This aspect will visit every IAM role in the app and attach the boundary
const boundaryArn = `arn:aws:iam::${deployEnv.account}:policy/${config.projectName}-permission-boundary`;
Aspects.of(app).add(new PermissionsBoundaryAspect(boundaryArn));

// --- Step 4: Create the stack ---
new LambdaStack(app, `${config.projectName}-Lambda-${config.environment}`, {
  env: deployEnv,
  stackName: `${config.projectName}-lambda-${config.environment}`,
  description: `HelloWorld Lambda example with permission boundary (${config.environment})`,
});

// --- Step 5: Add automated compliance scanning ---
// cdk-nag AwsSolutionsChecks runs during synthesis and validates all resources
// against AWS Solutions Library best practices.
// This provides automated security, reliability, and compliance checks.
Aspects.of(app).add(new AwsSolutionsChecks({ verbose: true }));

// Synthesize the CloudFormation template
app.synth();
