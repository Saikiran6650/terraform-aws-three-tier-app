output "alb_arn" {
  description = "ARN of the load balancer."
  value       = aws_lb.this.arn
}

output "alb_dns_name" {
  description = "DNS name of the load balancer. Point a Route53 alias record at this."
  value       = aws_lb.this.dns_name
}

output "alb_zone_id" {
  description = "Hosted zone id of the load balancer, required when creating an alias record."
  value       = aws_lb.this.zone_id
}

output "target_group_arn" {
  description = "ARN of the target group."
  value       = aws_lb_target_group.web.arn
}

output "autoscaling_group_name" {
  description = "Name of the Auto Scaling Group."
  value       = aws_autoscaling_group.web.name
}

output "launch_template_id" {
  description = "Id of the launch template."
  value       = aws_launch_template.web.id
}

output "instance_role_arn" {
  description = "ARN of the instance role. Grant additional access by attaching policies to this."
  value       = aws_iam_role.instance.arn
}

output "instance_role_name" {
  description = "Name of the instance role."
  value       = aws_iam_role.instance.name
}

output "https_enabled" {
  description = "Whether the load balancer is serving HTTPS. False means a plaintext listener was created."
  value       = local.https_enabled
}
