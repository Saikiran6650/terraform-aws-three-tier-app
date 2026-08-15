variable "name" {
  description = "Name prefix for the bucket. A random suffix is appended because bucket names are globally unique."
  type        = string
}

variable "versioning_enabled" {
  description = "Keep previous versions of overwritten objects. The lifecycle rule expires them so this does not grow without bound."
  type        = bool
  default     = true
}

variable "noncurrent_version_expiration_days" {
  description = "Days to retain a non-current object version before deleting it."
  type        = number
  default     = 30
}

variable "transition_to_ia_days" {
  description = "Days before objects move to Standard-IA. Null disables the transition. Below 30 days AWS bills a minimum-duration charge that usually costs more than it saves."
  type        = number
  default     = null

  validation {
    condition     = var.transition_to_ia_days == null || var.transition_to_ia_days >= 30
    error_message = "Standard-IA has a 30-day minimum storage duration; transitioning sooner costs more than it saves."
  }
}

variable "kms_key_id" {
  description = "Customer-managed KMS key for object encryption. When null, SSE-S3 (AES256) is used, which is free."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Allow Terraform to delete a bucket that still contains objects. Should be false anywhere the data matters."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to the bucket."
  type        = map(string)
  default     = {}
}
