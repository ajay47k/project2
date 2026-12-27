terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.43"
    }
  }

  backend "s3" {}
}

variable "aws_account_id" {
  description = "Expected AWS account for this staging infrastructure."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Provide a 12-digit AWS account ID."
  }
}

provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [var.aws_account_id]
}

# A sample application-infrastructure resource, NOT the Terraform backend bucket.
resource "aws_s3_bucket" "staging" {
  bucket        = "project2-staging-${var.aws_account_id}"
  force_destroy = false

  tags = {
    Project     = "project2"
    Environment = "staging"
    ManagedBy   = "Terraform"
  }
}

resource "aws_s3_bucket_public_access_block" "staging" {
  bucket                  = aws_s3_bucket.staging.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

output "staging_bucket_name" {
  description = "Application infrastructure bucket managed independently of CD."
  value       = aws_s3_bucket.staging.bucket
}
