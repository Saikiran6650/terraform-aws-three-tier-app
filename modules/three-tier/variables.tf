variable "name" {
  description = "Application name. Combined with the environment to prefix every resource."
  type        = string
}

variable "environment" {
  description = "Environment name. \"prod\" switches on Multi-AZ, deletion protection, longer backups and the production interlocks in the underlying modules."
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be one of dev, staging, prod."
  }
}

# --- network (from terraform-aws-network-foundation) -----------------------

variable "vpc_id" {
  description = "VPC to deploy into. Read from the network foundation's remote state."
  type        = string
}

variable "public_subnet_ids" {
  description = "Public subnets for the load balancer. Two or more availability zones."
  type        = list(string)
}

variable "private_subnet_ids" {
  description = "Private subnets for the application tier. Egress via NAT, no inbound from the internet."
  type        = list(string)
}

variable "data_subnet_ids" {
  description = "Isolated data subnets for RDS. These have no route to NAT or the internet gateway."
  type        = list(string)
}

# --- application -----------------------------------------------------------

variable "app_port" {
  description = "Port the application listens on. Must be >= 1024; the container runs as a non-root user."
  type        = number
  default     = 8080

  validation {
    condition     = var.app_port >= 1024 && var.app_port <= 65535
    error_message = "app_port must be between 1024 and 65535."
  }
}

variable "container_image" {
  description = "Container image to run, pinned by digest or git-sha tag. A mutable tag such as :latest makes the running revision unknowable from the manifest, which makes rollback a guess."
  type        = string

  validation {
    condition     = !endswith(var.container_image, ":latest")
    error_message = "Refusing the :latest tag. Deploy by digest or by an immutable git-sha tag."
  }
}

variable "health_check_path" {
  description = "Path the load balancer checks. Point at readiness, not liveness."
  type        = string
  default     = "/readyz"
}

variable "deregistration_delay" {
  description = "Seconds the load balancer keeps sending in-flight requests to a draining target. Keep below the application's shutdown drain."
  type        = number
  default     = 20
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention for application logs."
  type        = number
  default     = 30
}

# --- compute ---------------------------------------------------------------

variable "instance_type" {
  description = "EC2 instance type for the application tier."
  type        = string
  default     = "t3.small"
}

variable "ami_owner" {
  description = "AMI owner account. \"amazon\" for Amazon Linux."
  type        = string
  default     = "amazon"
}

variable "ami_name_filter" {
  description = "AMI name pattern. Resolved at plan time so the fleet tracks the current patched image instead of a stale hardcoded ID."
  type        = string
  default     = "al2023-ami-2023.*-kernel-6.1-x86_64"
}

variable "ami_architecture" {
  description = "CPU architecture. Must match the instance type family: arm64 for Graviton (t4g, m7g), x86_64 otherwise."
  type        = string
  default     = "x86_64"

  validation {
    condition     = contains(["x86_64", "arm64"], var.ami_architecture)
    error_message = "ami_architecture must be x86_64 or arm64."
  }
}

variable "root_volume_size" {
  description = "Root volume size in GiB. Always encrypted."
  type        = number
  default     = 20
}

variable "min_size" {
  description = "Minimum instances. Production requires at least 2."
  type        = number
  default     = 2
}

variable "max_size" {
  description = "Maximum instances. Needs headroom above min_size so an instance refresh can launch replacements before terminating."
  type        = number
  default     = 6
}

variable "desired_capacity" {
  description = "Starting instance count. Ignored on later applies once scaling is active."
  type        = number
  default     = 2
}

variable "health_check_grace_period" {
  description = "Seconds after launch before health checks count. Must exceed application cold start plus image pull."
  type        = number
  default     = 180
}

variable "cpu_target_value" {
  description = "CPU percentage the autoscaling group holds."
  type        = number
  default     = 60
}

variable "enable_request_scaling" {
  description = "Also scale on requests per target. More directly correlated with load than CPU for an I/O-bound service."
  type        = bool
  default     = false
}

# --- TLS -------------------------------------------------------------------

variable "enable_https" {
  description = "Terminate TLS at the load balancer and redirect port 80 to 443. Requires certificate_arn."
  type        = bool
  default     = true
}

variable "certificate_arn" {
  description = "ACM certificate ARN, in the same region as the load balancer."
  type        = string
  default     = null
}

variable "access_logs_bucket" {
  description = "S3 bucket for ALB access logs. Null disables them."
  type        = string
  default     = null
}

# --- database --------------------------------------------------------------

variable "db_engine" {
  description = "Database engine."
  type        = string
  default     = "postgres"
}

variable "db_engine_version" {
  description = "Engine major version. Minor upgrades are applied in the maintenance window."
  type        = string
  default     = "16.4"
}

variable "db_parameter_group_family" {
  description = "Parameter group family. Must match the engine version."
  type        = string
  default     = "postgres16"
}

variable "db_instance_class" {
  description = "Database instance class. The t4g family is Graviton and cheaper than the x86 equivalent."
  type        = string
  default     = "db.t4g.small"
}

variable "db_port" {
  description = "Database port. 5432 for PostgreSQL, 3306 for MySQL."
  type        = number
  default     = 5432
}

variable "db_name" {
  description = "Name of the initial database."
  type        = string
  default     = "appdb"
}

variable "db_master_username" {
  description = "Master username."
  type        = string
  default     = "dbadmin"
}

variable "db_iam_username" {
  description = "Database user the application authenticates as via IAM. Must be created inside the database and granted rds_iam; Terraform cannot create it."
  type        = string
  default     = "app_user"
}

variable "iam_database_authentication_enabled" {
  description = "Allow the application to connect with a short-lived IAM token instead of a password."
  type        = bool
  default     = true
}

variable "db_allocated_storage" {
  description = "Initial database storage in GiB."
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  description = "Storage autoscaling ceiling in GiB."
  type        = number
  default     = 100
}

# --- operations ------------------------------------------------------------

variable "alarm_sns_topic_arns" {
  description = "SNS topics notified by the database alarms. An alarm with no action is a dashboard decoration."
  type        = list(string)
  default     = []
}

variable "additional_managed_policy_arns" {
  description = "Extra managed policies for the application role, beyond Session Manager access."
  type        = list(string)
  default     = []
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary for the application role. Caps what it can ever be granted."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
