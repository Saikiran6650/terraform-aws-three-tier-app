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
# Web tier: internet-facing ALB in the public subnets, Auto Scaling Group in the private
# subnets. Instances have no public IP and are reachable only through the load balancer.
#
# The original repository ran two standalone EC2 instances with a hardcoded AMI, SSH open to
# the world, and no load balancer. Every one of those is addressed here — see
# docs/MIGRATION.md for the item-by-item mapping.
# ---------------------------------------------------------------------------

locals {
  tags = merge(var.tags, {
    Module = "terraform-aws-three-tier-app/web-tier"
  })

  # HTTPS is served whenever a certificate is available. Without one the module serves HTTP
  # and the environment README says so plainly, rather than pretending the plaintext listener
  # is fine.
  https_enabled = var.certificate_arn != null && var.certificate_arn != ""
}

# The AMI comes from the SSM public parameter, not a hardcoded ID.
#
# A hardcoded AMI is region-locked, silently ages out of support, and means every new instance
# launches an image that stopped receiving patches months ago. Resolving it at plan time means
# a replacement instance always gets the current patched image — at the cost that a plan can
# show a launch template change when AWS publishes a new AMI, which is the correct trade.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

# ---------------------------------------------------------------------------
# Instance IAM role
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  name_prefix        = "${var.name}-web-"
  description        = "Role assumed by web tier instances."
  assume_role_policy = data.aws_iam_policy_document.assume_role.json

  tags = local.tags
}

# SSM Session Manager replaces SSH entirely: no inbound port, no key pair to distribute or
# rotate, no key material that can be committed to a repository, and every session recorded
# in CloudTrail. This single managed policy is what makes the absence of port 22 practical
# rather than merely principled.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.instance.name
  policy_arn = "arn:${var.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Least privilege on the application bucket: list scoped to the bucket, object actions scoped
# to its contents, and nothing else. The original policy used the same shape, which was one of
# the better parts of it, so it is preserved.
data "aws_iam_policy_document" "app" {
  count = var.app_bucket_arn == null ? 0 : 1

  statement {
    sid       = "ListApplicationBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [var.app_bucket_arn]
  }

  statement {
    sid    = "ReadWriteApplicationObjects"
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]

    resources = ["${var.app_bucket_arn}/*"]
  }
}

resource "aws_iam_role_policy" "app" {
  count = var.app_bucket_arn == null ? 0 : 1

  name_prefix = "${var.name}-app-"
  role        = aws_iam_role.instance.id
  policy      = data.aws_iam_policy_document.app[0].json
}

# IAM database authentication.
#
# The original repository granted "rds:Connect", which is not a valid IAM action and therefore
# granted nothing while looking like it granted something. The correct action is
# "rds-db:connect", and the resource is a dbuser ARN built from the DB *resource id* — not the
# instance identifier — naming the specific database user.
data "aws_iam_policy_document" "db_connect" {
  count = var.db_resource_id == null ? 0 : 1

  statement {
    sid       = "ConnectToDatabaseAsApplicationUser"
    effect    = "Allow"
    actions   = ["rds-db:connect"]
    resources = ["arn:${var.partition}:rds-db:${var.region}:${var.account_id}:dbuser:${var.db_resource_id}/${var.db_iam_username}"]
  }
}

resource "aws_iam_role_policy" "db_connect" {
  count = var.db_resource_id == null ? 0 : 1

  name_prefix = "${var.name}-dbconnect-"
  role        = aws_iam_role.instance.id
  policy      = data.aws_iam_policy_document.db_connect[0].json
}

resource "aws_iam_instance_profile" "instance" {
  name_prefix = "${var.name}-web-"
  role        = aws_iam_role.instance.name

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Launch template
# ---------------------------------------------------------------------------

resource "aws_launch_template" "web" {
  name_prefix   = "${var.name}-web-"
  image_id      = data.aws_ssm_parameter.al2023.value
  instance_type = var.instance_type

  # No key_name. There is no SSH access, so there is no key pair to reference — which is why
  # there was no private key to commit in the first place.

  iam_instance_profile {
    arn = aws_iam_instance_profile.instance.arn
  }

  vpc_security_group_ids = [var.web_security_group_id]

  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = var.root_volume_size
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  # IMDSv2 required, not optional.
  #
  # IMDSv1 answers an unauthenticated GET, so any server-side request forgery in the
  # application can read the instance's IAM credentials. Requiring the token exchange closes
  # that; the hop limit of 1 stops a container on the instance from reaching it at all.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  monitoring {
    enabled = var.detailed_monitoring
  }

  user_data = base64encode(var.user_data)

  tag_specifications {
    resource_type = "instance"
    tags          = merge(local.tags, { Name = "${var.name}-web" })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(local.tags, { Name = "${var.name}-web-root" })
  }

  tags = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# ---------------------------------------------------------------------------
# Load balancer
# ---------------------------------------------------------------------------

resource "aws_lb" "this" {
  name_prefix        = substr(var.name, 0, 6)
  internal           = false
  load_balancer_type = "application"
  security_groups    = [var.alb_security_group_id]
  subnets            = var.public_subnet_ids

  drop_invalid_header_fields = true
  enable_deletion_protection = var.enable_deletion_protection

  # Longer than the application's shutdown timeout so the ALB stops sending new requests to a
  # draining target before the target stops accepting them.
  idle_timeout = 60

  dynamic "access_logs" {
    for_each = var.access_logs_bucket == null ? [] : [1]

    content {
      bucket  = var.access_logs_bucket
      prefix  = "alb/${var.name}"
      enabled = true
    }
  }

  tags = local.tags
}

resource "aws_lb_target_group" "web" {
  name_prefix = substr(var.name, 0, 6)
  port        = var.app_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "instance"

  # Points at the application's readiness endpoint, not at "/". Readiness knows whether the
  # instance can actually serve — a 200 from the index page does not.
  health_check {
    enabled             = true
    path                = var.health_check_path
    port                = "traffic-port"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  # Must exceed the application's drain window, or the ALB cuts connections while the
  # instance is still finishing in-flight requests.
  deregistration_delay = var.deregistration_delay

  tags = local.tags

  lifecycle {
    create_before_destroy = true
  }
}

# --- listeners ---------------------------------------------------------------

resource "aws_lb_listener" "https" {
  count = local.https_enabled ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.ssl_policy
  certificate_arn   = var.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }

  tags = local.tags
}

# Port 80 answers with a permanent redirect and never forwards to a target, so no request is
# served over plaintext.
resource "aws_lb_listener" "http_redirect" {
  count = local.https_enabled ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  tags = local.tags
}

# Fallback for environments without a certificate. Deliberately separate from the redirect
# listener above so the two can never both exist, and so the plaintext path is obvious in a
# plan rather than buried in a conditional.
resource "aws_lb_listener" "http_plain" {
  count = local.https_enabled ? 0 : 1

  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }

  tags = local.tags

  lifecycle {
    precondition {
      condition     = !var.require_https
      error_message = "require_https is true but no certificate_arn was supplied, so the load balancer would serve plaintext HTTP. Provide a certificate or set require_https = false for this environment."
    }
  }
}

# ---------------------------------------------------------------------------
# Auto Scaling Group
# ---------------------------------------------------------------------------

resource "aws_autoscaling_group" "web" {
  name_prefix = "${var.name}-web-"

  min_size         = var.min_size
  max_size         = var.max_size
  desired_capacity = var.desired_capacity

  vpc_zone_identifier = var.private_subnet_ids
  target_group_arns   = [aws_lb_target_group.web.arn]

  # ELB health, not just EC2 health. EC2 health only knows whether the hypervisor thinks the
  # instance is running; ELB health knows whether the application is answering. Without this
  # an instance whose application has died stays in service indefinitely.
  health_check_type         = "ELB"
  health_check_grace_period = var.health_check_grace_period

  # Waits for instances to pass the target group health check before considering the group
  # healthy, so a broken deployment fails the apply instead of quietly replacing capacity.
  wait_for_capacity_timeout = "10m"
  min_elb_capacity          = var.min_size

  launch_template {
    id      = aws_launch_template.web.id
    version = aws_launch_template.web.latest_version
  }

  # Rolling replacement on launch template changes, keeping most of the fleet in service.
  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 50
      instance_warmup        = var.health_check_grace_period
    }

    triggers = ["launch_template"]
  }

  dynamic "tag" {
    for_each = merge(local.tags, { Name = "${var.name}-web" })

    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
    # desired_capacity drifts as scaling policies act on it. Without this, every plan after a
    # scale event proposes resetting the fleet size.
    ignore_changes = [desired_capacity]
  }
}

# Target tracking rather than step scaling: it needs one number instead of a set of thresholds
# and cooldowns, and it is far harder to misconfigure into flapping.
resource "aws_autoscaling_policy" "cpu" {
  name                   = "${var.name}-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.web.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }

    target_value = var.cpu_target_utilisation
  }
}
