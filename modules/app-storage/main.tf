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
# Application object storage.
#
# The original repository created a bare `aws_s3_bucket` with no versioning, no encryption,
# no public access block and no lifecycle rules. A bare bucket is not catastrophic on its own,
# but it is the shape that becomes a headline: default settings plus one careless policy edit
# is how buckets end up public.
#
# Every hardening control here is a separate resource because AWS split them out of the bucket
# resource in provider v4. Declaring them explicitly is not verbosity — each one is a decision.
# ---------------------------------------------------------------------------

locals {
  tags = merge(var.tags, {
    Module = "terraform-aws-three-tier-app/app-storage"
  })
}

resource "aws_s3_bucket" "this" {
  bucket_prefix = "${var.name}-"

  # Object storage frequently outlives the stack that created it. Guard it.
  force_destroy = var.force_destroy

  tags = merge(local.tags, { Name = var.name })
}

# Four separate settings, all of which must be true for the bucket to be reliably private.
# Blocking public policies is the one that matters most: it makes a bucket un-publishable even
# if someone later attaches a permissive policy by mistake.
resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  # Disables ACLs entirely, so access is governed by policy alone. Two overlapping permission
  # systems is how a bucket ends up more open than anyone intended.
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = var.versioning_enabled ? "Enabled" : "Suspended"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.kms_key_id == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.kms_key_id
    }

    # Cuts KMS request costs substantially on a bucket with many small objects, by reusing a
    # data key rather than calling KMS per object.
    bucket_key_enabled = var.kms_key_id != null
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  # Versioning without expiry means every overwrite is retained forever and the bill grows
  # without anyone noticing.
  rule {
    id     = "expire-noncurrent-versions"
    status = var.versioning_enabled ? "Enabled" : "Disabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_expiration_days
    }
  }

  # A failed multipart upload leaves parts that are billed but invisible in the console.
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  dynamic "rule" {
    for_each = var.transition_to_ia_days == null ? [] : [1]

    content {
      id     = "transition-to-infrequent-access"
      status = "Enabled"

      filter {}

      transition {
        days          = var.transition_to_ia_days
        storage_class = "STANDARD_IA"
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

# Deny plaintext requests, and deny uploads that are not encrypted. The first stops data
# crossing the network unprotected; the second stops an object being written without
# encryption by a client that overrides the bucket default.
data "aws_iam_policy_document" "bucket" {
  statement {
    sid    = "DenyInsecureTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions = ["s3:*"]

    resources = [
      aws_s3_bucket.this.arn,
      "${aws_s3_bucket.this.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }

  statement {
    sid    = "DenyUnencryptedObjectUploads"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.this.arn}/*"]

    condition {
      test     = "StringNotEquals"
      variable = "s3:x-amz-server-side-encryption"
      values   = [var.kms_key_id == null ? "AES256" : "aws:kms"]
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id
  policy = data.aws_iam_policy_document.bucket.json

  # The policy must not land before public access is blocked, or there is a window in which a
  # policy is attached to an unprotected bucket.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
