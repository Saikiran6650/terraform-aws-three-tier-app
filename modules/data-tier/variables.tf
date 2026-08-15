variable "name" {
  description = "Name prefix for the database and its supporting resources."
  type        = string
}

variable "data_subnet_ids" {
  description = "Isolated data subnets from the network foundation. These have no NAT route, so the database has no outbound internet path."
  type        = list(string)

  validation {
    condition     = length(var.data_subnet_ids) >= 2
    error_message = "RDS requires a subnet group spanning at least two availability zones, even for a single-AZ instance."
  }
}

variable "db_security_group_id" {
  description = "Security group for the instance, from the tier-security-groups module."
  type        = string
}

variable "partition" {
  description = "AWS partition, used to build managed policy ARNs."
  type        = string
  default     = "aws"
}

# --- engine ------------------------------------------------------------------

variable "engine_version" {
  description = "MySQL engine version. The parameter group family is derived from this."
  type        = string
  default     = "8.0"
}

variable "instance_class" {
  description = "RDS instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "database_name" {
  description = "Name of the initial database."
  type        = string
  default     = "appdb"
}

variable "master_username" {
  description = "Master username. The password is generated and rotated by Secrets Manager, never set here."
  type        = string
  default     = "admin_user"

  validation {
    condition     = !contains(["admin", "root", "mysql", "guest"], lower(var.master_username))
    error_message = "The master_username must not be a reserved or obvious name. MySQL rejects some of these outright, and the rest are the first thing anyone tries."
  }
}

variable "port" {
  description = "Database port."
  type        = number
  default     = 3306
}

# --- storage -----------------------------------------------------------------

variable "allocated_storage" {
  description = "Initial storage in GiB."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Ceiling for storage autoscaling in GiB. Set equal to allocated_storage to disable autoscaling."
  type        = number
  default     = 100
}

variable "kms_key_id" {
  description = "Customer-managed KMS key for storage and the master secret. When null, the AWS-managed key is used."
  type        = string
  default     = null
}

# --- availability and recovery ----------------------------------------------

variable "multi_az" {
  description = "Run a synchronous standby in a second availability zone. Roughly doubles cost and is the difference between a zone failure being a failover and being an outage."
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Automated backup retention in days. Zero disables backups entirely, which the module forbids alongside multi_az."
  type        = number
  default     = 7

  validation {
    condition     = var.backup_retention_days >= 0 && var.backup_retention_days <= 35
    error_message = "RDS accepts a backup retention period between 0 and 35 days."
  }
}

variable "backup_window" {
  description = "Daily backup window in UTC, format hh24:mi-hh24:mi. Should not overlap the maintenance window."
  type        = string
  default     = "03:00-04:00"
}

variable "maintenance_window" {
  description = "Weekly maintenance window in UTC, format ddd:hh24:mi-ddd:hh24:mi."
  type        = string
  default     = "sun:04:30-sun:05:30"
}

variable "skip_final_snapshot" {
  description = "Destroy without taking a final snapshot. Acceptable in a throwaway environment; never in one holding data anyone would miss."
  type        = bool
  default     = false
}

variable "deletion_protection" {
  description = "Refuse to delete the instance until this is turned off. Enforced true when is_production is set."
  type        = bool
  default     = true
}

variable "is_production" {
  description = "Marks the environment as production, which enforces deletion protection via a precondition."
  type        = bool
  default     = false
}

variable "apply_immediately" {
  description = "Apply modifications at once rather than in the next maintenance window. Some changes cause a restart."
  type        = bool
  default     = false
}

# --- observability -----------------------------------------------------------

variable "performance_insights_enabled" {
  description = "Enable Performance Insights. Free at seven days retention and the fastest route to diagnosing a slow query."
  type        = bool
  default     = true
}

variable "monitoring_interval" {
  description = "Enhanced monitoring granularity in seconds: 0, 1, 5, 10, 15, 30 or 60. Zero disables it."
  type        = number
  default     = 60

  validation {
    condition     = contains([0, 1, 5, 10, 15, 30, 60], var.monitoring_interval)
    error_message = "The monitoring_interval must be one of 0, 1, 5, 10, 15, 30, 60."
  }
}

variable "alarm_actions" {
  description = "SNS topic ARNs notified by the CloudWatch alarms. When null, no alarms are created."
  type        = list(string)
  default     = null
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
