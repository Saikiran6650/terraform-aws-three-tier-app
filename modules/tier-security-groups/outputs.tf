output "alb_security_group_id" {
  description = "Security group for the load balancer."
  value       = aws_security_group.alb.id
}

output "web_security_group_id" {
  description = "Security group for the web tier instances."
  value       = aws_security_group.web.id
}

output "db_security_group_id" {
  description = "Security group for the database. Accepts traffic only from the web tier and has no egress."
  value       = aws_security_group.db.id
}
