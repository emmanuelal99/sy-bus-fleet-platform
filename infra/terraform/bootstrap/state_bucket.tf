# S3 bucket that stores Terraform state for every layer of the project.
# State describes everything Terraform manages, so it is locked down.

resource "aws_s3_bucket" "tfstate" {
  #checkov:skip=CKV_AWS_18:Access logging would need a second bucket; CloudTrail in the landing zone already records API access.
  #checkov:skip=CKV_AWS_144:Cross-region replication is not needed; versioning protects against mistakes and the state can be rebuilt.
  #checkov:skip=CKV2_AWS_62:Event notifications are not needed for a state bucket.
  #checkov:skip=CKV_AWS_145:SSE-KMS with the AWS managed key is used; a customer managed key is a future improvement.
  bucket = "${local.name}-tfstate-${local.account_id}" # account ID makes the name unique

  lifecycle {
    prevent_destroy = true # protect state from an accidental `terraform destroy`
  }
}

# Keep every previous version of the state, so a bad change can be rolled back.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Encrypt state at rest.
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

# State must never be public.
resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket                  = aws_s3_bucket.tfstate.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Only the bucket owner owns objects; ACLs are switched off.
resource "aws_s3_bucket_ownership_controls" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# Refuse any request that is not over HTTPS.
resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.tfstate.arn, "${aws_s3_bucket.tfstate.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.tfstate]
}

# Delete old state versions after 90 days so storage doesn't grow forever.
resource "aws_s3_bucket_lifecycle_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
