variable "region" {
  description = "AWS region. Must match the region the network foundation was deployed into."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Application name, used to prefix every resource."
  type        = string
  default     = "orders"
}

variable "state_bucket" {
  description = "S3 bucket holding Terraform state. Used to read the network foundation's outputs. Set to the same value as the backend bucket."
  type        = string
  default     = "tfstate-CHANGEME-123456789012"
}

variable "container_image" {
  description = <<-EOT
    Image built by the sample-service repository, pinned to an immutable git-sha tag.

    In the GitOps phase this value stops being edited by hand: the delivery pipeline updates
    it, and the change arrives as a reviewable pull request.
  EOT
  type        = string
  default     = "ghcr.io/saikiran6650/sample-service:main"
}
