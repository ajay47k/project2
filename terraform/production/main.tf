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
  description = "Expected account for production infrastructure."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "Provide a 12-digit AWS account ID."
  }
}

variable "environment" {
  description = "Production module accepts only the production environment."
  type        = string
  validation {
    condition     = var.environment == "production"
    error_message = "This module must target production."
  }
}

provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [var.aws_account_id]
}

# Separate application-infrastructure bucket, not the state backend.
resource "aws_s3_bucket" "production" {
  bucket        = "project2-${var.environment}-${var.aws_account_id}"
  force_destroy = false
  lifecycle {
    prevent_destroy = true
  }
  tags = {
    Project     = "project2"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

resource "aws_s3_bucket_public_access_block" "production" {
  bucket                  = aws_s3_bucket.production.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

output "production_bucket_name" {
  description = "Private application infrastructure bucket."
  value       = aws_s3_bucket.production.bucket
}
