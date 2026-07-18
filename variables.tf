variable "env_name" {
  description = "Deployment environment name (dev | staging | prod)"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.env_name)
    error_message = "env_name must be one of: dev, staging, prod."
  }
}

variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "us-east-1"
}

variable "force_destroy" {
  description = "Allow destruction of stateful resources (true for dev, false for staging/prod)"
  type        = bool
  default     = false
}

variable "log_retention_days" {
  description = "CloudWatch log retention in days"
  type        = number
  default     = 7
}

variable "sqs_visibility_timeout" {
  description = "SQS main queue visibility timeout in seconds"
  type        = number
  default     = 30
}

variable "sqs_max_receive_count" {
  description = "Max receive count before a message is sent to the DLQ"
  type        = number
  default     = 3
}

variable "lambda_batch_size" {
  description = "SQS event source batch size for Lambda"
  type        = number
  default     = 10
}
