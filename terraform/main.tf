# Chapter 6, Step 2: App Runner (for existing App Runner customers only).
# For new AWS customers, use the separate ecs-express/ configuration instead.
terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.43"
    }
  }
}

provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [split(".", var.ecr_image_identifier)[0]]
}

variable "ecr_image_identifier" {
  description = "The full URI of the Docker image in the Ohio ECR repository, including a tag or digest."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}\\.dkr\\.ecr\\.us-east-2\\.amazonaws\\.com/simple-flask-app[:@].+$", var.ecr_image_identifier))
    error_message = "Provide a tagged or digest-pinned image URI from the simple-flask-app ECR repository in us-east-2."
  }
}

# The repository already exists. Terraform reads it instead of recreating it.
data "aws_ecr_repository" "app" {
  name = "simple-flask-app"
}

# App Runner needs its own role to pull the image from private ECR.
resource "aws_iam_role" "apprunner_ecr_access" {
  name = "project2-apprunner-ecr-access"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "build.apprunner.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "apprunner_ecr_access" {
  name = "Project2EcrPull"
  role = aws_iam_role.apprunner_ecr_access.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:DescribeImages",
          "ecr:GetDownloadUrlForLayer"
        ]
        Resource = data.aws_ecr_repository.app.arn
      }
    ]
  })
}

resource "aws_apprunner_service" "staging" {
  service_name = "simple-flask-app-staging"

  source_configuration {
    authentication_configuration {
      access_role_arn = aws_iam_role.apprunner_ecr_access.arn
    }

    image_repository {
      image_identifier      = var.ecr_image_identifier
      image_repository_type = "ECR"

      image_configuration {
        port = "8080"
      }
    }

    auto_deployments_enabled = false
  }

  health_check_configuration {
    protocol = "HTTP"
    path     = "/"
  }

  depends_on = [aws_iam_role_policy.apprunner_ecr_access]
}

output "service_url" {
  description = "HTTPS endpoint for the staging application."
  value       = "https://${aws_apprunner_service.staging.service_url}"
}
