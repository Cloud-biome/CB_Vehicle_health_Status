# aws-serverless-pipeline

Event-driven serverless pipeline on AWS built with Terraform + Java 21 Lambdas.

## Architecture

```mermaid
flowchart LR
    A[API Gateway] -->|PutEvents| B[EventBridge\ncustom bus]
    B -->|rule: source=myapp.orders| C[SQS\nOrders Queue]
    C -->|batchSize 10| D[Processor Lambda\nJava 21]
    D -->|PutItem| E[(DynamoDB\neventId PK + timestamp SK)]
    C -->|maxReceiveCount 3| F[SQS DLQ]
    F -->|batchSize 10| G[Notifier Lambda\nJava 21]
    G -->|Publish| H[SNS\nAlert Topic]
    F -->|ApproximateNumberOfMessagesVisible > 0| I[CloudWatch Alarm]
    I -->|Alarm action| H
```

## Project Structure

```
├── main.tf                                               # All AWS resources
├── variables.tf                                          # Input variable definitions
├── outputs.tf                                            # Stack outputs
├── pom.xml                                               # Maven build (fat JAR via shade plugin)
├── envs/
│   ├── dev.tfvars
│   ├── staging.tfvars
│   └── prod.tfvars
├── src/main/java/com/pipeline/
│   ├── processor/
│   │   ├── ProcessorHandler.java                         # Validates + writes orders to DynamoDB
│   │   └── OrderEvent.java                               # Order POJO with validation
│   └── notifier/
│       └── NotifierHandler.java                          # Publishes DLQ messages to SNS
├── .github/workflows/deploy.yml                          # GitHub Actions CI/CD
└── .env.example                                          # Required environment variables
```

## Prerequisites

- [Terraform](https://developer.hashicorp.com/terraform/install) >= 1.6.0
- Java 21 (Amazon Corretto recommended)
- Maven 3.9+
- AWS credentials configured (`aws configure` or environment variables)

## Deploy

```bash
# 1. Build the Lambda fat JAR
mvn package -q

# 2. Initialise Terraform
terraform init

# 3. Deploy to dev
terraform apply -var-file=envs/dev.tfvars

# 4. Deploy to staging
terraform apply -var-file=envs/staging.tfvars

# 5. Deploy to prod
terraform apply -var-file=envs/prod.tfvars
```

## Per-Environment Configuration

| Setting            | dev     | staging | prod    |
|--------------------|---------|---------|---------|
| force_destroy      | true    | false   | false   |
| log_retention_days | 7       | 30      | 90      |

## CI/CD (GitHub Actions)

| Trigger                | Deploys to |
|------------------------|------------|
| Push to `main`         | dev        |
| Push to `release/**`   | staging    |
| After staging (manual) | prod       |

Manual approval for prod is enforced via a GitHub Environment with required reviewers.

### OIDC Setup (no stored AWS keys)

1. Create an IAM OIDC provider for `token.actions.githubusercontent.com`
2. Create an IAM role with a trust policy scoped to your repo
3. Add the role ARN as `AWS_DEPLOY_ROLE_ARN` in GitHub repo secrets
4. Add `AWS_REGION` in GitHub repo secrets

## Sending a Test Event

```bash
aws events put-events --entries '[
  {
    "Source": "myapp.orders",
    "DetailType": "OrderPlaced",
    "Detail": "{\"orderId\":\"ord-001\",\"customerId\":\"cust-123\",\"amount\":99.99}",
    "EventBusName": "serverless-pipeline-dev-bus"
  }
]'
```
