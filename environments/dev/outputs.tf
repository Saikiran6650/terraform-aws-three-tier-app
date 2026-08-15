output "application_url" {
  description = "Base URL of the dev application."
  value       = module.app.application_url
}

output "alb_dns_name" {
  description = "Load balancer DNS name."
  value       = module.app.alb_dns_name
}

output "autoscaling_group_name" {
  description = "Autoscaling group name, for triggering an instance refresh."
  value       = module.app.autoscaling_group_name
}

output "database_endpoint" {
  description = "Database endpoint. Reachable only from the application tier."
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

output "ami_id" {
  description = "AMI currently resolved by the launch template."
  value       = module.app.ami_id
}
