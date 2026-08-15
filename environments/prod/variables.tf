variable "region" {
  description = "AWS region. Must match the region the network foundation was deployed into."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Application name, used to prefix every resource."
  type        = string
  default     = "orders"
}

variable "state_bucket" {
  description = "S3 bucket holding Terraform state, used to read the network foundation's outputs."
  type        = string
  default     = "tfstate-CHANGEME-123456789012"
}

variable "container_image" {
  description = "Image pinned to an immutable git-sha tag. Promoted from dev by bumping this value in a reviewed pull request, never by rebuilding."
  type        = string

  validation {
    condition     = !endswith(var.container_image, ":latest") && !endswith(var.container_image, ":main")
    error_message = "Production must pin an immutable tag or digest. :latest and :main are mutable, which makes the running revision unknowable and rollback a guess."
  }
}

variable "certificate_arn" {
  description = "ACM certificate ARN for the HTTPS listener, in the same region as the load balancer. Required — production refuses plain HTTP."
  type        = string
}

variable "access_logs_bucket" {
  description = "S3 bucket for ALB access logs. Its policy must allow the regional ELB service account to write."
  type        = string
  default     = null
}

variable "alarm_sns_topic_arns" {
  description = "SNS topics notified by the database alarms."
  type        = list(string)
  default     = []
}
