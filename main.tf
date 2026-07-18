terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    null = {
      source  = "hashicorp/null"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

locals {
  prefix     = "serverless-pipeline-${var.env_name}"
  lambda_jar = "${path.module}/target/pipeline-lambda.jar"
}

# ── Build Lambda JAR ──────────────────────────────────────────────────────────

resource "null_resource" "lambda_build" {
  triggers = {
    src_hash = sha256(join("", [
      filesha256("${path.module}/src/main/java/com/pipeline/processor/ProcessorHandler.java"),
      filesha256("${path.module}/src/main/java/com/pipeline/processor/OrderEvent.java"),
      filesha256("${path.module}/src/main/java/com/pipeline/notifier/NotifierHandler.java"),
      filesha256("${path.module}/pom.xml"),
    ]))
  }

  provisioner "local-exec" {
    command = "mvn package -q"
  }
}

# ── DynamoDB ──────────────────────────────────────────────────────────────────

resource "aws_dynamodb_table" "events" {
  name         = "${local.prefix}-events"
  billing_mode = "PAY_PER_REQUEST"

  hash_key  = "eventId"
  range_key = "timestamp"

  attribute {
    name = "eventId"
    type = "S"
  }

  attribute {
    name = "timestamp"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  lifecycle {
    prevent_destroy = false
  }

  tags = { Environment = var.env_name }
}

# ── SQS DLQ ───────────────────────────────────────────────────────────────────

resource "aws_sqs_queue" "dlq" {
  name                      = "${local.prefix}-dlq"
  message_retention_seconds = 1209600 # 14 days

  tags = { Environment = var.env_name }
}

# ── SQS Main Queue ────────────────────────────────────────────────────────────

resource "aws_sqs_queue" "orders" {
  name                       = "${local.prefix}-queue"
  visibility_timeout_seconds = var.sqs_visibility_timeout

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = var.sqs_max_receive_count
  })

  tags = { Environment = var.env_name }
}

resource "aws_sqs_queue_policy" "orders_allow_eventbridge" {
  queue_url = aws_sqs_queue.orders.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowEventBridgeSend"
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sqs:SendMessage"
      Resource  = aws_sqs_queue.orders.arn
      Condition = {
        ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_bus.orders.arn }
      }
    }]
  })
}

# ── EventBridge ───────────────────────────────────────────────────────────────

resource "aws_cloudwatch_event_bus" "orders" {
  name = "${local.prefix}-bus"
}

resource "aws_cloudwatch_event_rule" "orders" {
  name           = "${local.prefix}-orders-rule"
  event_bus_name = aws_cloudwatch_event_bus.orders.name

  event_pattern = jsonencode({
    source = ["myapp.orders"]
  })
}

resource "aws_cloudwatch_event_target" "orders_to_sqs" {
  rule           = aws_cloudwatch_event_rule.orders.name
  event_bus_name = aws_cloudwatch_event_bus.orders.name
  target_id      = "OrdersQueueTarget"
  arn            = aws_sqs_queue.orders.arn
}

# ── SNS Alert Topic ───────────────────────────────────────────────────────────

resource "aws_sns_topic" "alerts" {
  name = "${local.prefix}-alerts"
  tags = { Environment = var.env_name }
}

# ── IAM: Processor Lambda ─────────────────────────────────────────────────────

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "processor" {
  name               = "${local.prefix}-processor-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "processor_dynamo" {
  name = "dynamo-write"
  role = aws_iam_role.processor.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["dynamodb:PutItem"]
      Resource = aws_dynamodb_table.events.arn
    }]
  })
}

resource "aws_iam_role_policy" "processor_sqs" {
  name = "sqs-consume"
  role = aws_iam_role.processor.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:GetQueueAttributes"
      ]
      Resource = aws_sqs_queue.orders.arn
    }]
  })
}

resource "aws_iam_role_policy_attachment" "processor_logs" {
  role       = aws_iam_role.processor.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# ── IAM: Notifier Lambda ──────────────────────────────────────────────────────

resource "aws_iam_role" "notifier" {
  name               = "${local.prefix}-notifier-role"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

resource "aws_iam_role_policy" "notifier_sns" {
  name = "sns-publish"
  role = aws_iam_role.notifier.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sns:Publish"]
      Resource = aws_sns_topic.alerts.arn
    }]
  })
}

resource "aws_iam_role_policy" "notifier_sqs" {
  name = "dlq-consume"
  role = aws_iam_role.notifier.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "sqs:ReceiveMessage",
        "sqs:DeleteMessage",
        "sqs:GetQueueAttributes"
      ]
      Resource = aws_sqs_queue.dlq.arn
    }]
  })
}

resource "aws_iam_role_policy_attachment" "notifier_logs" {
  role       = aws_iam_role.notifier.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

# ── CloudWatch Log Groups ─────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "processor" {
  name              = "/aws/lambda/${local.prefix}-processor"
  retention_in_days = var.log_retention_days
  tags              = { Environment = var.env_name }
}

resource "aws_cloudwatch_log_group" "notifier" {
  name              = "/aws/lambda/${local.prefix}-notifier"
  retention_in_days = var.log_retention_days
  tags              = { Environment = var.env_name }
}

# ── Processor Lambda ──────────────────────────────────────────────────────────

resource "aws_lambda_function" "processor" {
  function_name    = "${local.prefix}-processor"
  role             = aws_iam_role.processor.arn
  runtime          = "java21"
  handler          = "com.pipeline.processor.ProcessorHandler::handleRequest"
  filename         = local.lambda_jar
  source_code_hash = filebase64sha256(local.lambda_jar)
  timeout          = 25
  memory_size      = 512

  environment {
    variables = {
      TABLE_NAME = aws_dynamodb_table.events.name
      ENV_NAME   = var.env_name
    }
  }

  depends_on = [null_resource.lambda_build, aws_cloudwatch_log_group.processor]
  tags       = { Environment = var.env_name }
}

resource "aws_lambda_event_source_mapping" "processor_sqs" {
  event_source_arn = aws_sqs_queue.orders.arn
  function_name    = aws_lambda_function.processor.arn
  batch_size       = var.lambda_batch_size
  enabled          = true
}

# ── Notifier Lambda ───────────────────────────────────────────────────────────

resource "aws_lambda_function" "notifier" {
  function_name    = "${local.prefix}-notifier"
  role             = aws_iam_role.notifier.arn
  runtime          = "java21"
  handler          = "com.pipeline.notifier.NotifierHandler::handleRequest"
  filename         = local.lambda_jar
  source_code_hash = filebase64sha256(local.lambda_jar)
  timeout          = 25
  memory_size      = 512

  environment {
    variables = {
      ALERT_TOPIC_ARN = aws_sns_topic.alerts.arn
      ENV_NAME        = var.env_name
    }
  }

  depends_on = [null_resource.lambda_build, aws_cloudwatch_log_group.notifier]
  tags       = { Environment = var.env_name }
}

resource "aws_lambda_event_source_mapping" "notifier_dlq" {
  event_source_arn = aws_sqs_queue.dlq.arn
  function_name    = aws_lambda_function.notifier.arn
  batch_size       = var.lambda_batch_size
  enabled          = true
}

# ── CloudWatch Alarm on DLQ depth ────────────────────────────────────────────

resource "aws_cloudwatch_metric_alarm" "dlq_depth" {
  alarm_name          = "${local.prefix}-dlq-depth"
  alarm_description   = "Messages in DLQ — processing failures detected"
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    QueueName = aws_sqs_queue.dlq.name
  }

  alarm_actions = [aws_sns_topic.alerts.arn]
  tags          = { Environment = var.env_name }
}
