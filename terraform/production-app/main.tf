terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.43"
    }
  }

  backend "s3" {}
}

locals {
  account_id = "490084508871"
  name       = "project2-production-app"
}

provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [local.account_id]

  default_tags {
    tags = {
      Project     = "project2"
      Environment = "production-app"
      ManagedBy   = "Terraform"
    }
  }
}

variable "ecr_image_identifier" {
  description = "Immutable Project 2 ECR image that passed the staging smoke test."
  type        = string

  validation {
    condition     = can(regex("^490084508871\\.dkr\\.ecr\\.us-east-2\\.amazonaws\\.com/simple-flask-app@sha256:[0-9a-f]{64}$", var.ecr_image_identifier))
    error_message = "Provide a digest-pinned image URI from the Project 2 ECR repository in us-east-2."
  }
}

data "aws_vpc" "app" {
  tags = {
    Name        = local.name
    Project     = "project2"
    Environment = "production-app"
  }
}

data "aws_subnets" "public" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.app.id]
  }

  tags = {
    Environment = "production-app"
    Tier        = "public"
  }
}

resource "aws_ecs_express_gateway_service" "app" {
  service_name            = local.name
  cluster                 = local.name
  execution_role_arn      = "arn:aws:iam::${local.account_id}:role/${local.name}-execution"
  infrastructure_role_arn = "arn:aws:iam::${local.account_id}:role/${local.name}-express"
  cpu                     = "256"
  memory                  = "512"
  health_check_path       = "/"
  wait_for_steady_state   = true

  network_configuration {
    subnets = sort(data.aws_subnets.public.ids)
  }

  primary_container {
    image          = var.ecr_image_identifier
    container_port = 8080

    aws_logs_configuration {
      log_group         = "/ecs/${local.name}"
      log_stream_prefix = "flask"
    }
  }

  scaling_target {
    min_task_count            = 3
    max_task_count            = 6
    auto_scaling_metric       = "AVERAGE_CPU"
    auto_scaling_target_value = 60
  }

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = length(data.aws_subnets.public.ids) == 3
      error_message = "The dedicated production foundation must provide three tagged public subnets."
    }
  }
}

output "service_url" {
  description = "Generated HTTPS endpoint for the production Flask service."
  value       = aws_ecs_express_gateway_service.app.ingress_paths[0].endpoint
}

output "service_arn" {
  description = "ARN of the underlying production ECS service."
  value       = aws_ecs_express_gateway_service.app.service_arn
}
