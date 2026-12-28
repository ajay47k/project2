mock_provider "aws" {}

override_data {
  target = data.aws_iam_role.execution
  values = { arn = "arn:aws:iam::490084508871:role/project2-ecs-task-execution" }
}

override_data {
  target = data.aws_iam_role.infrastructure
  values = { arn = "arn:aws:iam::490084508871:role/project2-ecs-express-infrastructure" }
}

variables {
  ecr_image_identifier = "490084508871.dkr.ecr.us-east-2.amazonaws.com/simple-flask-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}

run "isolated_temporary_staging" {
  command = plan

  variables {
    staging_run_owner = "123456-2"
  }

  assert {
    condition = (
      aws_ecs_cluster.staging.name == "project2-stage-123456-2" &&
      aws_ecs_express_gateway_service.staging.service_name == "project2-stage-123456-2" &&
      aws_ecs_cluster.staging.tags["Project2Run"] == "123456-2" &&
      aws_ecs_express_gateway_service.staging.tags["Project2Run"] == "123456-2"
    )
    error_message = "Temporary cluster and service identities must be bound to the exact run attempt."
  }
}

run "historical_staging_identity" {
  command = plan

  assert {
    condition = (
      aws_ecs_cluster.staging.name == "project2-staging" &&
      aws_ecs_express_gateway_service.staging.service_name == "simple-flask-app-staging" &&
      !contains(keys(aws_ecs_cluster.staging.tags), "Project2Run")
    )
    error_message = "The historical staging deployment must keep its established identity."
  }
}

run "reject_failure_rehearsal_on_shared_staging" {
  command = plan

  variables {
    rehearse_failed_rollout = true
  }

  expect_failures = [aws_ecs_express_gateway_service.staging]
}
