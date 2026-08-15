terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# ---------------------------------------------------------------------------
# Data tier: MySQL on RDS, in the VPC's isolated data subnets.
#
# The original repository's RDS instance was unencrypted, single-AZ, had no backups,
# skip_final_snapshot = true, no subnet group (so it landed in the default VPC), and took its
# master password from a Terraform variable — which puts the password in plan output and in
# state. Every one of those is corrected here.
# ---------------------------------------------------------------------------

locals {
  tags = merge(var.tags, {
    Module = "terraform-aws-three-tier-app/data-tier"
  })

  # Family is derived from the version so the parameter group cannot drift away from the
  # engine it is attached to.
  parameter_group_family = "mysql${join(".", slice(split(".", var.engine_version), 0, 1))}.0"
}

# Placing the instance in the data subnets is what makes the tier isolation real. Those
# subnets have no NAT route, so the database has no outbound internet path at all.
resource "aws_db_subnet_group" "this" {
  name_prefix = "${var.name}-"
  description = "Isolated data tier subnets for ${var.name}"
  subnet_ids  = var.data_subnet_ids

  tags = merge(local.tags, { Name = "${var.name}-db-subnets" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_parameter_group" "this" {
  name_prefix = "${var.name}-"
  family      = local.parameter_group_family
  description = "Parameter group for ${var.name}"

  # Refuse unencrypted client connections. Encrypting the volume protects data at rest;
  # this protects it in transit between the application and the database.
  parameter {
    name  = "require_secure_transport"
    value = "ON"
  }

  # Log queries slower than a second so a performance problem is diagnosable after the fact
  # rather than only while it is happening.
  parameter {
    name  = "slow_query_log"
    value = "1"
  }

  parameter {
    name  = "long_query_time"
    value = "1"
  }

  tags = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# Enhanced monitoring needs a role that RDS itself assumes to publish OS-level metrics.
data "aws_iam_policy_document" "monitoring_assume_role" {
  count = var.monitoring_interval > 0 ? 1 : 0

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["monitoring.rds.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "monitoring" {
  count = var.monitoring_interval > 0 ? 1 : 0

  name_prefix        = "${var.name}-rds-mon-"
  assume_role_policy = data.aws_iam_policy_document.monitoring_assume_role[0].json

  tags = local.tags
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count = var.monitoring_interval > 0 ? 1 : 0

  role       = aws_iam_role.monitoring[0].name
  policy_arn = "arn:${var.partition}:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

resource "aws_db_instance" "this" {
  identifier_prefix = "${var.name}-"

  engine         = "mysql"
  engine_version = var.engine_version
  instance_class = var.instance_class

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"

  # Encryption at rest. Cannot be enabled on an existing unencrypted instance — the only
  # migration path is a snapshot restore, which is why it belongs in the first apply.
  storage_encrypted = true
  kms_key_id        = var.kms_key_id

  db_name  = var.database_name
  username = var.master_username

  # No password variable anywhere.
  #
  # A Terraform variable holding the master password appears in plan output, in state, and in
  # any CI log that echoes a plan. manage_master_user_password hands generation and rotation
  # to Secrets Manager; Terraform never sees the value.
  manage_master_user_password   = true
  master_user_secret_kms_key_id = var.kms_key_id

  # Lets the application authenticate with a short-lived IAM token instead of a stored
  # password. Paired with the rds-db:connect policy in the web tier.
  iam_database_authentication_enabled = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  parameter_group_name   = aws_db_parameter_group.this.name
  vpc_security_group_ids = [var.db_security_group_id]

  # Never reachable from the internet. The subnets have no route to one either, so this is
  # belt and braces — which is appropriate for the one setting whose failure is catastrophic.
  publicly_accessible = false
  port                = var.port

  multi_az = var.multi_az

  backup_retention_period = var.backup_retention_days
  backup_window           = var.backup_window
  maintenance_window      = var.maintenance_window
  copy_tags_to_snapshot   = true
  delete_automated_backups = false

  # A final snapshot on destroy. The original set skip_final_snapshot = true, which means an
  # accidental destroy is unrecoverable.
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name}-final-${formatdate("YYYYMMDDhhmmss", timestamp())}"

  deletion_protection = var.deletion_protection

  auto_minor_version_upgrade = true
  apply_immediately          = var.apply_immediately

  performance_insights_enabled          = var.performance_insights_enabled
  performance_insights_retention_period = var.performance_insights_enabled ? 7 : null

  monitoring_interval = var.monitoring_interval
  monitoring_role_arn = var.monitoring_interval > 0 ? aws_iam_role.monitoring[0].arn : null

  # Without this, the logs stay on the instance and are lost when it is replaced.
  enabled_cloudwatch_logs_exports = ["error", "slowquery"]

  tags = merge(local.tags, { Name = var.name })

  lifecycle {
    # The final snapshot name embeds timestamp(), which changes on every plan. Ignoring it
    # prevents a permanent spurious diff.
    ignore_changes = [final_snapshot_identifier]

    precondition {
      condition     = !var.multi_az || var.backup_retention_days > 0
      error_message = "Multi-AZ without backups is a contradiction: it protects against zone failure but not against deletion or corruption. Set backup_retention_days > 0."
    }

    precondition {
      condition     = var.deletion_protection || !var.is_production
      error_message = "deletion_protection must be enabled when is_production is true."
    }
  }
}

# ---------------------------------------------------------------------------
# Alarms
#
# A database with no alarms is a database whose problems are discovered by users.
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "cpu" {
  count = var.alarm_actions == null ? 0 : 1

  alarm_name          = "${var.name}-rds-cpu-high"
  alarm_description   = "RDS CPU sustained above 80% for 15 minutes."
  namespace           = "AWS/RDS"
  metric_name         = "CPUUtilization"
  statistic           = "Average"
  period              = 300
  evaluation_periods  = 3
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.this.identifier
  }

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions

  tags = local.tags
}

resource "aws_cloudwatch_metric_alarm" "storage" {
  count = var.alarm_actions == null ? 0 : 1

  alarm_name        = "${var.name}-rds-storage-low"
  alarm_description = "RDS free storage below 10% of allocated capacity."
  namespace         = "AWS/RDS"
  metric_name       = "FreeStorageSpace"
  statistic         = "Average"
  period            = 300
  evaluation_periods = 2
  # Bytes. Storage autoscaling should act first; this alarm catches the case where it cannot.
  threshold           = var.allocated_storage * 1024 * 1024 * 1024 * 0.1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"

  dimensions = {
    DBInstanceIdentifier = aws_db_instance.this.identifier
  }

  alarm_actions = var.alarm_actions
  ok_actions    = var.alarm_actions

  tags = local.tags
}
