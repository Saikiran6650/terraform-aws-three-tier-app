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
# Tier-chained security groups.
#
# This preserves the one genuinely good idea from the original repository: each tier accepts
# traffic only from the security group of the tier in front of it, never from a CIDR block.
# Referencing a security group rather than an address range means the rule stays correct when
# instances are replaced, when the ASG scales, and when subnets are renumbered — there is no
# address to go stale.
#
# The chain is:
#
#   internet ──443/80──> alb ──8080──> web ──8080──> app ──3306──> db
#
# and nothing reaches back the other way. The db tier has no egress route to the internet at
# all (the VPC's data subnets have no NAT route), so even a full compromise of the database
# host has no outbound path.
#
# Rules are defined as standalone aws_vpc_security_group_*_rule resources rather than inline
# ingress/egress blocks. Inline blocks are authoritative for the whole group: adding a rule
# elsewhere causes Terraform to silently delete it on the next apply, and the two styles
# cannot be mixed on one group.
# ---------------------------------------------------------------------------

locals {
  tags = merge(var.tags, {
    Module = "terraform-aws-three-tier-app/tier-security-groups"
  })
}

# --- ALB ---------------------------------------------------------------------

resource "aws_security_group" "alb" {
  name_prefix = "${var.name}-alb-"
  description = "Public entry point. Accepts HTTPS from the internet and forwards to the web tier."
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = "${var.name}-alb", Tier = "edge" })

  # The ALB is referenced by the target group and listeners. Replacing it requires creating
  # the replacement before destroying the original, or the apply deadlocks on dependencies.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = local.tags
}

# Port 80 exists only to serve a 301 to HTTPS. The listener performs a redirect action and
# never forwards to a target, so no plaintext request reaches an instance.
resource "aws_vpc_security_group_ingress_rule" "alb_http_redirect" {
  count = var.enable_http_redirect ? 1 : 0

  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet, redirected to HTTPS by the listener"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"

  tags = local.tags
}

resource "aws_vpc_security_group_egress_rule" "alb_to_web" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward to the web tier"
  referenced_security_group_id = aws_security_group.web.id
  from_port                    = var.app_port
  to_port                      = var.app_port
  ip_protocol                  = "tcp"

  tags = local.tags
}

# --- Web tier ----------------------------------------------------------------

resource "aws_security_group" "web" {
  name_prefix = "${var.name}-web-"
  description = "Web tier. Accepts traffic only from the load balancer."
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = "${var.name}-web", Tier = "web" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "web_from_alb" {
  security_group_id            = aws_security_group.web.id
  description                  = "Application traffic from the load balancer only"
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = var.app_port
  to_port                      = var.app_port
  ip_protocol                  = "tcp"

  tags = local.tags
}

# NOTE: there is deliberately no port 22 rule anywhere in this module.
#
# The original repository opened SSH to 0.0.0.0/0. Rather than narrowing that to a bastion
# CIDR, shell access is provided by SSM Session Manager, which needs no inbound rule at all,
# no key material to distribute or rotate, and logs every session to CloudTrail.

resource "aws_vpc_security_group_egress_rule" "web_https_out" {
  security_group_id = aws_security_group.web.id
  description       = "HTTPS egress for package updates, SSM and AWS APIs"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"

  tags = local.tags
}

resource "aws_vpc_security_group_egress_rule" "web_to_db" {
  security_group_id            = aws_security_group.web.id
  description                  = "Database traffic to the data tier"
  referenced_security_group_id = aws_security_group.db.id
  from_port                    = var.db_port
  to_port                      = var.db_port
  ip_protocol                  = "tcp"

  tags = local.tags
}

# --- Data tier ---------------------------------------------------------------

resource "aws_security_group" "db" {
  name_prefix = "${var.name}-db-"
  description = "Data tier. Accepts database traffic only from the web tier. No egress."
  vpc_id      = var.vpc_id

  tags = merge(local.tags, { Name = "${var.name}-db", Tier = "data" })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "db_from_web" {
  security_group_id            = aws_security_group.db.id
  description                  = "Database traffic from the web tier only"
  referenced_security_group_id = aws_security_group.web.id
  from_port                    = var.db_port
  to_port                      = var.db_port
  ip_protocol                  = "tcp"

  tags = local.tags
}

# The data tier has NO egress rule.
#
# A security group with no egress rules denies all outbound traffic. RDS does not initiate
# connections, so removing the path costs nothing and closes the most convenient exfiltration
# route out of the most sensitive tier.
#
# AWS attaches an allow-all egress rule when a security group is created through the API, but
# the Terraform aws_security_group resource explicitly removes it and requires egress to be
# declared. Since no aws_vpc_security_group_egress_rule targets this group, it ends with none.
# That is a Terraform-specific behaviour worth knowing: the same group created by hand in the
# console would be wide open outbound.
