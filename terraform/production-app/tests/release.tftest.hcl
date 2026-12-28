mock_provider "aws" {}

override_data {
  target = data.aws_subnets.public
  values = { ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1", "subnet-0123456789abcdef2"] }
}

variables {
  ecr_image_identifier = "490084508871.dkr.ecr.us-east-2.amazonaws.com/simple-flask-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}

run "production_release_plan" {
  command = plan

  assert {
    condition     = aws_ecs_express_gateway_service.app.primary_container[0].image == var.ecr_image_identifier
    error_message = "The production service must use the exact promoted ECR image."
  }

  assert {
    condition     = aws_ecs_express_gateway_service.app.scaling_target[0].min_task_count == 3
    error_message = "The production service must maintain its three-task baseline."
  }
}

run "reject_tagged_image" {
  command = plan

  variables {
    ecr_image_identifier = "490084508871.dkr.ecr.us-east-2.amazonaws.com/simple-flask-app:latest"
  }

  expect_failures = [var.ecr_image_identifier]
}

run "reject_incomplete_network" {
  command = plan

  override_data {
    target = data.aws_subnets.public
    values = { ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"] }
  }

  expect_failures = [aws_ecs_express_gateway_service.app]
}
