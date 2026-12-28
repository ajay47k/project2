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
