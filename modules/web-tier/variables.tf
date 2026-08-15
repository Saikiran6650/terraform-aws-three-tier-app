variable "name" {
  description = "Name prefix for every resource in the web tier."
  type        = string
}

variable "vpc_id" {
  description = "VPC id, from the network-foundation remote state."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnets for the load balancer. Two or more availability zones are required by ALB."
  type        = list(string)

  validation {
    condition     = length(var.public_subnet_ids) >= 2
    error_message = "An Application Load Balancer requires subnets in at least two availability zones."
  }
}

variable "private_subnet_ids" {
  description = "Private subnets for the instances. Instances get no public IP and are reachable only through the load balancer."
  type        = list(string)

  validation {
    condition     = length(var.private_subnet_ids) >= 2
    error_message = "At least two availability zones are required for the Auto Scaling Group to survive a zone failure."
  }
}

# --- identity ----------------------------------------------------------------

variable "account_id" {
  description = "AWS account id, used to build the rds-db:connect resource ARN."
  type        = string
}

variable "region" {
  description = "AWS region, used to build the rds-db:connect resource ARN."
  type        = string
}

variable "partition" {
  description = "AWS partition. 'aws' in commercial regions, 'aws-us-gov' in GovCloud."
  type        = string
  default     = "aws"
}

# --- security groups ---------------------------------------------------------

variable "alb_security_group_id" {
  description = "Security group for the load balancer, from the tier-security-groups module."
  type        = string
}

variable "web_security_group_id" {
  description = "Security group for the instances, from the tier-security-groups module."
  type        = string
}

# --- compute -----------------------------------------------------------------

variable "instance_type" {
  description = "EC2 instance type for the web tier."
  type        = string
  default     = "t3.small"
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB. Always encrypted."
  type        = number
  default     = 20
}

variable "detailed_monitoring" {
  description = "Enable one-minute CloudWatch metrics instead of five-minute. Costs extra; worth it where autoscaling decisions depend on it."
  type        = bool
  default     = false
}

variable "user_data" {
  description = "Instance bootstrap script, passed unencoded. The module base64-encodes it."
  type        = string
  default     = ""
}

# --- scaling -----------------------------------------------------------------

variable "min_size" {
  description = "Minimum instances. Two or more keeps the tier available through a single zone failure."
  type        = number
  default     = 2
}

variable "max_size" {
  description = "Maximum instances."
  type        = number
  default     = 6
}

variable "desired_capacity" {
  description = "Starting capacity. Ignored on subsequent applies so scaling activity does not show as drift."
  type        = number
  default     = 2
}

variable "cpu_target_utilisation" {
  description = "Average CPU percentage the target tracking policy aims to hold."
  type        = number
  default     = 60

  validation {
    condition     = var.cpu_target_utilisation > 0 && var.cpu_target_utilisation <= 90
    error_message = "The cpu_target_utilisation must be between 1 and 90; a target above 90 leaves no headroom to scale before saturation."
  }
}

variable "health_check_grace_period" {
  description = "Seconds to wait after launch before health checks count. Must exceed realistic application start time or the group replaces instances in a loop."
  type        = number
  default     = 120
}

# --- load balancer -----------------------------------------------------------

variable "app_port" {
  description = "Port the application listens on."
  type        = number
  default     = 8080
}

variable "health_check_path" {
  description = "Target group health check path. Should be the application's readiness endpoint, not its index page."
  type        = string
  default     = "/readyz"
}

variable "deregistration_delay" {
  description = "Seconds the load balancer waits for in-flight requests before removing a target. Must exceed the application's drain window."
  type        = number
  default     = 45
}

variable "certificate_arn" {
  description = "ACM certificate for the HTTPS listener. When null the module serves plaintext HTTP, which require_https can forbid."
  type        = string
  default     = null
}

variable "require_https" {
  description = "Fail the plan rather than create a plaintext listener. Should be true in any environment handling real traffic."
  type        = bool
  default     = true
}

variable "ssl_policy" {
  description = "ALB TLS negotiation policy. The default requires TLS 1.2 or better and excludes known-weak ciphers."
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "access_logs_bucket" {
  description = "S3 bucket for ALB access logs. When null, access logging is disabled."
  type        = string
  default     = null
}

variable "enable_deletion_protection" {
  description = "Prevent the load balancer being destroyed by an accidental apply."
  type        = bool
  default     = false
}

# --- application wiring ------------------------------------------------------

variable "app_bucket_arn" {
  description = "Application S3 bucket the instance role may read and write. When null, no bucket policy is attached."
  type        = string
  default     = null
}

variable "db_resource_id" {
  description = "RDS *resource id* (not the identifier) used to build the rds-db:connect ARN. When null, no database policy is attached."
  type        = string
  default     = null
}

variable "db_iam_username" {
  description = "Database user the instance role may authenticate as via IAM."
  type        = string
  default     = "app_user"
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
