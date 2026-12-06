# Remote state for the cluster stack: one S3 bucket, versioned, encrypted,
# private, and TLS-only. Locking uses S3 conditional writes (use_lockfile in
# the cluster stack's backend block), so there is no DynamoDB lock table.

resource "aws_s3_bucket" "state" {
  # Bucket names are global across all AWS accounts. Owner plus project is
  # unique enough and keeps the account ID out of the name.
  bucket = "${lower(var.github_owner)}-${var.project}-tfstate"

  # Deleting this bucket loses track of everything the cluster stack created.
  # Terraform refuses to plan that. Remove this block on purpose if the project
  # is ever retired.
  lifecycle {
    prevent_destroy = true
  }
}

# Every state write keeps the previous version, so a bad apply or a corrupted
# write can be rolled back by restoring the older object.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# S3 already encrypts new objects with SSE-S3 by default. Declaring it makes
# the setting visible in code review instead of implied.
resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Old versions only matter for recovering from a bad write. Expire them after
# 90 days so the bucket does not grow forever.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }

  # Versioning has to be on before a noncurrent-version rule means anything.
  depends_on = [aws_s3_bucket_versioning.state]
}

# State files can hold secrets in plain text, so refuse any request that is not
# over TLS. This is the control AWS Security Hub checks as S3.5.
data "aws_iam_policy_document" "state_tls_only" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_tls_only.json

  # S3 can reject two configuration changes that hit the same bucket at once.
  # Ordering these two keeps the first apply from failing intermittently.
  depends_on = [aws_s3_bucket_public_access_block.state]
}
