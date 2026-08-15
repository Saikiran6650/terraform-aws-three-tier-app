output "application_url" {
  description = "Base URL of the production application."
  value       = module.app.application_url
}

output "alb_dns_name" {
  description = "Load balancer DNS name. Target of the Route53 alias record."
  value       = module.app.alb_dns_name
}

output "alb_zone_id" {
  description = "Load balancer hosted zone ID, required for the Route53 alias record."
  value       = module.app.alb_zone_id
}

output "autoscaling_group_name" {
  description = "Autoscaling group name, for triggering an instance refresh."
  value       = module.app.autoscaling_group_name
}

output "database_endpoint" {
  description = "Database endpoint. Reachable only from the application tier's security group."
  value       = module.app.database_endpoint
}

output "database_secret_arn" {
  description = "Secrets Manager secret holding the database master password."
  value       = module.app.database_secret_arn
}

output "assets_bucket_name" {
  description = "Application assets bucket."
  value       = module.app.assets_bucket_name
}

output "log_group_name" {
  description = "CloudWatch log group receiving application logs."
  value       = module.app.log_group_name
}

output "security_group_ids" {
  description = "The three tier security groups."
  value       = module.app.security_group_ids
}

output "ami_id" {
  description = "AMI currently resolved by the launch template."
  value       = module.app.ami_id
}
