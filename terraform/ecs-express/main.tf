# Current alternative for accounts not eligible to use AWS App Runner.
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

variable "rehearse_failed_rollout" {
  description = "Serve synthetic HTTP errors during an ephemeral staging rehearsal."
  type        = bool
  default     = false
}

locals {
  # Keep ALB probes healthy so the canary receives traffic and triggers the
  # managed rollout alarm. The temporary deployment guard isolates this mode.
  rehearsal_app = <<-PYTHON
    from wsgiref.simple_server import make_server

    def application(environ, start_response):
        is_health_check = environ.get("HTTP_USER_AGENT") == "ELB-HealthChecker/2.0"
        status = "200 OK" if is_health_check else "503 Service Unavailable"
        start_response(status, [("Content-Type", "text/plain")])
        return [b"Temporary staging rollback rehearsal"]

    make_server("0.0.0.0", 8080, application).serve_forever()
  PYTHON
}

resource "aws_ecs_cluster" "staging" {
  name = "project2-staging"
}

# Service roles are one-time AWS bootstrap resources; the GitHub role cannot create IAM roles.
data "aws_iam_role" "execution" {
  name = "project2-ecs-task-execution"
}

data "aws_iam_role" "infrastructure" {
  name = "project2-ecs-express-infrastructure"
}

resource "aws_ecs_express_gateway_service" "staging" {
  service_name            = "simple-flask-app-staging"
  cluster                 = aws_ecs_cluster.staging.name
  execution_role_arn      = data.aws_iam_role.execution.arn
  infrastructure_role_arn = data.aws_iam_role.infrastructure.arn
  cpu                     = "256"
  memory                  = "512"
  health_check_path       = "/"
  wait_for_steady_state   = !var.rehearse_failed_rollout

  primary_container {
    image          = var.ecr_image_identifier
    container_port = 8080
    command        = var.rehearse_failed_rollout ? ["python", "-c", local.rehearsal_app] : null
  }

  # A single task for this learning/staging environment.
  scaling_target {
    min_task_count            = 1
    max_task_count            = 1
    auto_scaling_metric       = "AVERAGE_CPU"
    auto_scaling_target_value = 60
  }
}

output "service_url" {
  description = "The staging application's first generated ingress endpoint."
  value       = try(aws_ecs_express_gateway_service.staging.ingress_paths[0].endpoint, null)
}

output "service_arn" {
  description = "ARN of the ECS Express staging service."
  value       = aws_ecs_express_gateway_service.staging.service_arn
}
