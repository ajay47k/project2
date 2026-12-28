mock_provider "aws" {}

variables {
  aws_account_id = "490084508871"
  environment    = "production"
}

run "production_plan" {
  command = plan

  assert {
    condition     = aws_s3_bucket.production.bucket == "project2-production-490084508871"
    error_message = "Production bucket must use the production namespace."
  }

  assert {
    condition     = aws_s3_bucket_public_access_block.production.block_public_acls && aws_s3_bucket_public_access_block.production.ignore_public_acls && aws_s3_bucket_public_access_block.production.block_public_policy && aws_s3_bucket_public_access_block.production.restrict_public_buckets
    error_message = "All public access must be blocked."
  }
}

run "reject_staging" {
  command = plan
  variables {
    environment = "staging"
  }
  expect_failures = [var.environment]
}
