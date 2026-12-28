mock_provider "aws" {}

override_data {
  target = data.aws_availability_zones.available
  values = { names = ["us-east-2a", "us-east-2b", "us-east-2c"] }
}

override_data {
  target = data.aws_iam_role.iac_plan
  values = {
    assume_role_policy = <<-JSON
      {"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"sts:AssumeRoleWithWebIdentity",
      "Principal":{"Federated":"arn:aws:iam::490084508871:oidc-provider/token.actions.githubusercontent.com"},
      "Condition":{"StringEquals":{"token.actions.githubusercontent.com:aud":"sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub":"repo:ajay47k/project2:ref:refs/heads/main"}}}]}
    JSON
  }
}

override_data {
  target = data.aws_iam_role.iac_apply
  values = {
    assume_role_policy = <<-JSON
      {"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":"sts:AssumeRoleWithWebIdentity",
      "Principal":{"Federated":"arn:aws:iam::490084508871:oidc-provider/token.actions.githubusercontent.com"},
      "Condition":{"StringEquals":{"token.actions.githubusercontent.com:aud":"sts.amazonaws.com",
      "token.actions.githubusercontent.com:sub":"repo:ajay47k/project2:environment:production"}}}]}
    JSON
  }
}

override_resource {
  target          = aws_iam_role.staging_run
  override_during = plan
  values          = { unique_id = "AROAEXAMPLERUNOWNERID" }
}

run "production_foundation_plan" {
  command = plan

  assert {
    condition     = length(aws_subnet.public) == 3 && length(aws_route_table_association.public) == 3
    error_message = "Use one routed subnet in each of three Availability Zones."
  }

  assert {
    condition     = strcontains(aws_iam_role.deploy.assume_role_policy, ":environment:production-app\"")
    error_message = "Write access must be bound to the production-app GitHub environment."
  }
}

run "temporary_staging_role_scope" {
  command = plan

  assert {
    condition     = aws_iam_role.staging_run.assume_role_policy == data.aws_iam_role.iac_plan.assume_role_policy
    error_message = "The temporary staging role must inherit the verified main-branch OIDC trust."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.staging_run.policy).Statement :
      statement.Resource if try(contains(statement.Action, "s3:DeleteObject"), false)
    ]) == "arn:aws:s3:::project2-tfstate-490084508871-us-east-2/project2/app/staging-runs/*-*.tfstate.tflock"
    error_message = "Temporary staging can delete its lock files only."
  }

  assert {
    condition = one([
      for statement in jsondecode(aws_iam_role_policy.staging_run.policy).Statement :
      statement.Condition.StringEquals["aws:userid"] if try(contains(statement.Action, "ecs:DeleteExpressGatewayService"), false)
    ]) == "AROAEXAMPLERUNOWNERID:$${aws:ResourceTag/Project2Run}"
    error_message = "ECS teardown must match the session name to the existing resource owner tag."
  }
}
