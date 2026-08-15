/**
 * Composition of the three tiers.
 *
 * This module owns the *relationships* between tiers — which security group may reach which,
 * what the application is permitted to do, where the database lives. The individual resources
 * come from terraform-modules-library so that this file stays readable as an architecture
 * document rather than a wall of resource blocks.
 *
 * Tier isolation is enforced by security group references, not CIDR ranges. A rule that says
 * "port 5432 from the app tier's security group" keeps holding as instances are replaced by
 * autoscaling; a rule that says "port 5432 from 10.20.64.0/20" is correct only until the
 * subnet layout changes.
 */

locals {
  name_prefix = "${var.name}-${var.environment}"

  is_production = var.environment == "prod"

  tags = merge(var.tags, {
    Application = var.name
    Environment = var.environment
    Tier        = "application"
  })
}

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

# The AMI is resolved at plan time rather than hardcoded. A hardcoded AMI ID is
# region-specific, goes stale within weeks, and silently pins the fleet to an unpatched image.
data "aws_ami" "app" {
  most_recent = true
  owners      = [var.ami_owner]

  filter {
    name   = "name"
    values = [var.ami_name_filter]
  }

  filter {
    name   = "architecture"
    values = [var.ami_architecture]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ---------------------------------------------------------------------------
# Security groups — the load-bearing part of the design
#
#   internet ──▶ alb_sg ──▶ app_sg ──▶ db_sg
#
# Each tier accepts traffic only from the tier in front of it. There is no path from the
# internet to the database that does not traverse both intermediate groups, and no rule
# anywhere permits the database port from a CIDR block.
#
# IMPORTANT STRUCTURAL NOTE
#
# The three groups are created WITHOUT referencing each other, and the rules that link them
# are declared separately below.
#
# The obvious way to write this — putting "egress to app_sg" inside the alb_sg module and
# "ingress from alb_sg" inside the app_sg module — creates a dependency cycle: each module
# needs the other's ID before it can be planned. Terraform fails with `Error: Cycle:` and
# there is no ordering that resolves it, because the cycle is genuine rather than incidental.
#
# Splitting group creation from cross-tier rule creation breaks it. The groups depend on
# nothing but the VPC; the rules depend on two groups that already exist. This is why the
# security-group module exposes discrete rule resources rather than inline blocks.
# ---------------------------------------------------------------------------

module "alb_sg" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/security-group?ref=v0.2.0"

  name        = "${local.name_prefix}-alb"
  description = "Public edge. Accepts HTTPS from the internet, forwards to the application tier."
  vpc_id      = var.vpc_id

  # Only rules that reference the internet, not another tier.
  ingress_rules = concat(
    [{
      name        = "https"
      description = "HTTPS from the internet"
      from_port   = 443
      to_port     = 443
      protocol    = "tcp"
      cidr_ipv4   = "0.0.0.0/0"
    }],
    # Port 80 exists only to serve the redirect to 443. It never reaches a target.
    var.enable_https ? [{
      name        = "http-redirect"
      description = "HTTP from the internet, redirected to HTTPS at the listener"
      from_port   = 80
      to_port     = 80
      protocol    = "tcp"
      cidr_ipv4   = "0.0.0.0/0"
    }] : []
  )

  egress_rules = []

  tags = local.tags
}

module "app_sg" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/security-group?ref=v0.2.0"

  name        = "${local.name_prefix}-app"
  description = "Application tier. Accepts traffic only from the load balancer."
  vpc_id      = var.vpc_id

  # Deliberately no SSH rule.
  #
  # The previous iteration of this repository opened port 22 to 0.0.0.0/0. Access is now via
  # Session Manager, which tunnels over the SSM agent's outbound connection: no inbound rule,
  # no key material to distribute, and every session logged to CloudTrail.
  ingress_rules = []

  egress_rules = [{
    # Required for SSM, Secrets Manager, package repositories and CloudWatch. Egress leaves
    # via NAT; the gateway endpoints created by the network foundation keep S3 and DynamoDB
    # traffic off NAT entirely.
    name        = "https-outbound"
    description = "HTTPS to AWS APIs and package repositories via NAT"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_ipv4   = "0.0.0.0/0"
  }]

  tags = local.tags
}

module "db_sg" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/security-group?ref=v0.2.0"

  name        = "${local.name_prefix}-db"
  description = "Data tier. Accepts the database port from the application tier only."
  vpc_id      = var.vpc_id

  ingress_rules = []

  # No egress rules at all. The database has no reason to originate a connection, and the
  # data subnets have no route to NAT in any case — so this is the second, independent
  # control on the same risk.
  egress_rules = []

  tags = local.tags
}

# --- cross-tier rules ------------------------------------------------------
#
# Declared here rather than inside the modules, so the modules do not depend on each other.
# Each rule references two groups that already exist, which is a straight line rather than
# a cycle.

resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = module.alb_sg.security_group_id
  description                  = "Forward to the application tier"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = module.app_sg.security_group_id

  tags = merge(local.tags, { Name = "${local.name_prefix}-alb-to-app" })
}

resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = module.app_sg.security_group_id
  description                  = "Application traffic from the load balancer only"
  ip_protocol                  = "tcp"
  from_port                    = var.app_port
  to_port                      = var.app_port
  referenced_security_group_id = module.alb_sg.security_group_id

  tags = merge(local.tags, { Name = "${local.name_prefix}-app-from-alb" })
}

resource "aws_vpc_security_group_egress_rule" "app_to_db" {
  security_group_id            = module.app_sg.security_group_id
  description                  = "Database connections to the data tier"
  ip_protocol                  = "tcp"
  from_port                    = var.db_port
  to_port                      = var.db_port
  referenced_security_group_id = module.db_sg.security_group_id

  tags = merge(local.tags, { Name = "${local.name_prefix}-app-to-db" })
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = module.db_sg.security_group_id
  description                  = "Database connections from the application tier only"
  ip_protocol                  = "tcp"
  from_port                    = var.db_port
  to_port                      = var.db_port
  referenced_security_group_id = module.app_sg.security_group_id

  tags = merge(local.tags, { Name = "${local.name_prefix}-db-from-app" })
}

# ---------------------------------------------------------------------------
# Application storage
# ---------------------------------------------------------------------------

module "assets_bucket" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/s3?ref=v0.2.0"

  bucket_name = "${local.name_prefix}-assets-${data.aws_caller_identity.current.account_id}"

  versioning_enabled       = true
  deny_unencrypted_uploads = true
  is_production            = local.is_production
  force_destroy            = !local.is_production

  lifecycle_rules = [{
    id                                 = "expire-old-versions"
    prefix                             = ""
    noncurrent_version_expiration_days = local.is_production ? 90 : 7
  }]

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Application IAM
#
# Scoped to exactly what the application needs: read and write its own bucket prefix, read
# its own database secret, connect to its own database user, and talk to Session Manager.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "app" {
  statement {
    sid       = "ListOwnBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.assets_bucket.bucket_arn]
  }

  statement {
    sid    = "ReadWriteOwnObjects"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]

    resources = ["${module.assets_bucket.bucket_arn}/*"]
  }

  # IAM database authentication.
  #
  # The action is `rds-db:connect` on an `rds-db` ARN built from the instance's *resource id*.
  # An earlier version of this repository used `rds:Connect` on the instance ARN, which is not
  # a real IAM action and therefore granted nothing while appearing to grant access — the kind
  # of policy that passes review and fails at 3am.
  dynamic "statement" {
    for_each = var.iam_database_authentication_enabled ? [1] : []

    content {
      sid     = "ConnectToDatabaseWithIamAuth"
      effect  = "Allow"
      actions = ["rds-db:connect"]

      resources = [
        "arn:aws:rds-db:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:dbuser:${module.database.db_instance_resource_id}/${var.db_iam_username}",
      ]
    }
  }

  # Read the RDS-managed master password. Scoped to this instance's secret alone.
  dynamic "statement" {
    for_each = module.database.master_user_secret_arn == null ? [] : [1]

    content {
      sid       = "ReadDatabaseSecret"
      effect    = "Allow"
      actions   = ["secretsmanager:GetSecretValue"]
      resources = [module.database.master_user_secret_arn]
    }
  }

  statement {
    sid    = "WriteApplicationLogs"
    effect = "Allow"

    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]

    resources = ["${aws_cloudwatch_log_group.app.arn}:*"]
  }
}

module "app_role" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/iam-role?ref=v0.2.0"

  name        = "${local.name_prefix}-app"
  description = "Application tier instance role: own S3 prefix, own DB secret, Session Manager access."

  trusted_services        = ["ec2.amazonaws.com"]
  create_instance_profile = true

  inline_policies = {
    application = data.aws_iam_policy_document.app.json
  }

  # Session Manager replaces SSH. This is the managed policy that makes that work; it grants
  # no data-plane permissions, only the SSM agent's control channel.
  managed_policy_arns = concat(
    ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"],
    var.additional_managed_policy_arns,
  )

  permissions_boundary_arn = var.permissions_boundary_arn

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Web tier — load balancer
# ---------------------------------------------------------------------------

module "alb" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/alb?ref=v0.2.0"

  name   = substr("${local.name_prefix}-alb", 0, 32)
  vpc_id = var.vpc_id

  subnet_ids         = var.public_subnet_ids
  security_group_ids = [module.alb_sg.security_group_id]

  internal                      = false
  is_internet_facing_production = local.is_production

  enable_https    = var.enable_https
  certificate_arn = var.certificate_arn

  target_port     = var.app_port
  target_protocol = "HTTP"
  target_type     = "instance"

  # Points at readiness, not liveness. Liveness stays healthy while an instance is
  # deliberately draining, so an ALB checking it keeps sending traffic to a target that
  # is shutting down.
  health_check_path = var.health_check_path

  # Shorter than the application's own shutdown drain, so the load balancer stops sending
  # before the application stops accepting.
  deregistration_delay = var.deregistration_delay

  enable_deletion_protection = local.is_production
  access_logs_bucket         = var.access_logs_bucket

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Application tier — autoscaling group in private subnets
# ---------------------------------------------------------------------------

resource "aws_cloudwatch_log_group" "app" {
  name              = "/aws/ec2/${local.name_prefix}"
  retention_in_days = var.log_retention_days

  tags = local.tags
}

module "app_tier" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/asg?ref=v0.2.0"

  name = "${local.name_prefix}-app"

  ami_id        = data.aws_ami.app.id
  instance_type = var.instance_type

  # Private subnets. Nothing in the application tier has a public IP; inbound reaches it
  # only through the load balancer.
  subnet_ids         = var.private_subnet_ids
  security_group_ids = [module.app_sg.security_group_id]

  instance_profile_name = module.app_role.instance_profile_name
  target_group_arns     = [module.alb.target_group_arn]

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity
  is_production    = local.is_production

  root_volume_size = var.root_volume_size

  health_check_grace_period = var.health_check_grace_period

  enable_cpu_scaling = true
  cpu_target_value   = var.cpu_target_value

  enable_request_scaling = var.enable_request_scaling
  # The resource label ALBRequestCountPerTarget expects is the ALB and target group ARN
  # suffixes joined in a specific format. Building it here keeps the caller from having to
  # know that format.
  alb_target_group_label = "${module.alb.alb_arn_suffix}/${module.alb.target_group_arn_suffix}"

  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    app_port          = var.app_port
    environment       = var.environment
    log_group_name    = aws_cloudwatch_log_group.app.name
    aws_region        = data.aws_region.current.name
    db_secret_arn     = coalesce(module.database.master_user_secret_arn, "")
    db_host           = module.database.db_instance_address
    db_port           = module.database.db_instance_port
    db_name           = module.database.database_name
    assets_bucket     = module.assets_bucket.bucket_id
    container_image   = var.container_image
    health_check_path = var.health_check_path
  })

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Data tier — RDS in the isolated data subnets
# ---------------------------------------------------------------------------

module "database" {
  source = "git::https://github.com/Saikiran6650/terraform-modules-library.git//modules/rds?ref=v0.2.0"

  name          = substr("${local.name_prefix}-db", 0, 63)
  is_production = local.is_production

  engine                 = var.db_engine
  engine_version         = var.db_engine_version
  parameter_group_family = var.db_parameter_group_family
  instance_class         = var.db_instance_class
  port                   = var.db_port

  database_name   = var.db_name
  master_username = var.db_master_username

  # RDS generates, stores and rotates the password. It never enters Terraform state.
  manage_master_user_password         = true
  iam_database_authentication_enabled = var.iam_database_authentication_enabled

  # The isolated data subnets: no route to NAT, no route to the internet gateway.
  subnet_ids         = var.data_subnet_ids
  security_group_ids = [module.db_sg.security_group_id]

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = var.db_max_allocated_storage

  multi_az                = local.is_production
  backup_retention_period = local.is_production ? 30 : 7
  deletion_protection     = local.is_production
  skip_final_snapshot     = !local.is_production

  performance_insights_enabled = true
  monitoring_interval          = 60
  create_alarms                = true
  alarm_sns_topic_arns         = var.alarm_sns_topic_arns

  tags = local.tags
}
