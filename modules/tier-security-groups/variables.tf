variable "name" {
  description = "Name prefix for the security groups."
  type        = string
}

variable "vpc_id" {
  description = "VPC the security groups belong to. Comes from the network-foundation remote state."
  type        = string
}

variable "app_port" {
  description = "Port the application listens on. The load balancer forwards to this port, and only the load balancer may reach it."
  type        = number
  default     = 8080

  validation {
    condition     = var.app_port >= 1024 && var.app_port <= 65535
    error_message = "The app_port must be >= 1024; the application runs as a non-root user and cannot bind privileged ports."
  }
}

variable "db_port" {
  description = "Database port. 3306 for MySQL, 5432 for PostgreSQL."
  type        = number
  default     = 3306
}

variable "enable_http_redirect" {
  description = "Open port 80 on the load balancer so it can serve a 301 redirect to HTTPS. The listener never forwards plaintext to a target."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to every security group and rule."
  type        = map(string)
  default     = {}
}
