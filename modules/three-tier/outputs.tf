output "alb_dns_name" {
  description = "Public DNS name of the load balancer. Point a Route53 alias record at this."
  value       = module.alb.alb_dns_name
}

output "alb_zone_id" {
  description = "Load balancer hosted zone ID, required for a Route53 alias record."
  value       = module.alb.alb_zone_id
}

output "application_url" {
  description = "Base URL of the deployed application."
  value       = "${var.enable_https ? "https" : "http"}://${module.alb.alb_dns_name}"
}

output "target_group_arn" {
  description = "Target group ARN, for a deployment tool that shifts traffic between target groups."
  value       = module.alb.target_group_arn
}

output "autoscaling_group_name" {
  description = "Autoscaling group name. Use this to trigger an instance refresh or inspect capacity."
  value       = module.app_tier.autoscaling_group_name
}

output "app_role_arn" {
  description = "ARN of the application instance role."
  value       = module.app_role.role_arn
}

output "database_endpoint" {
  description = "Database endpoint, host:port. Reachable only from the application tier's security group."
  value       = module.database.db_instance_endpoint
}

output "database_secret_arn" {
  description = "Secrets Manager secret holding the RDS-managed master password. The password itself never passes through Terraform."
  value       = module.database.master_user_secret_arn
}

output "database_resource_id" {
  description = "Database resource ID, used in the rds-db:connect IAM policy."
  value       = module.database.db_instance_resource_id
}

output "assets_bucket_name" {
  description = "Application assets bucket."
  value       = module.assets_bucket.bucket_id
}

output "log_group_name" {
  description = "CloudWatch log group receiving application logs."
  value       = aws_cloudwatch_log_group.app.name
}

output "security_group_ids" {
  description = "The three tier security groups, for reference from other stacks."
  value = {
    alb      = module.alb_sg.security_group_id
    app      = module.app_sg.security_group_id
    database = module.db_sg.security_group_id
  }
}

output "ami_id" {
  description = "AMI the launch template resolved to. Worth recording — it changes as Amazon publishes patched images, and an instance refresh is what rolls it out."
  value       = data.aws_ami.app.id
}
