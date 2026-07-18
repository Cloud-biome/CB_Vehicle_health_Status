output "event_bus_name" {
  description = "EventBridge custom bus name"
  value       = aws_cloudwatch_event_bus.orders.name
}

output "orders_queue_url" {
  description = "SQS orders queue URL"
  value       = aws_sqs_queue.orders.url
}

output "dlq_url" {
  description = "SQS dead-letter queue URL"
  value       = aws_sqs_queue.dlq.url
}

output "dynamodb_table_name" {
  description = "DynamoDB events table name"
  value       = aws_dynamodb_table.events.name
}

output "alert_topic_arn" {
  description = "SNS alert topic ARN"
  value       = aws_sns_topic.alerts.arn
}

output "processor_function_name" {
  description = "Processor Lambda function name"
  value       = aws_lambda_function.processor.function_name
}

output "notifier_function_name" {
  description = "Notifier Lambda function name"
  value       = aws_lambda_function.notifier.function_name
}
