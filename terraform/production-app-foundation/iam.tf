# Use the existing immutable GitHub identity on main and scope production app
# changes to a separate protected GitHub environment.
data "aws_iam_role" "iac_plan" {
  name = "project2-production-plan"
}

data "aws_iam_role" "iac_apply" {
  name = "project2-production-apply"
}

locals {
  app_trust = replace(
    data.aws_iam_role.iac_apply.assume_role_policy,
    ":environment:production\"",
    ":environment:production-app\""
  )

  service_arn = "${local.ecs_arn}:service/${local.name}/${local.name}"
  ecr_arn     = "arn:aws:ecr:us-east-2:${local.account_id}:repository/simple-flask-app"
  plans_arn   = "${local.state_arn}/project2/app/production-plans/*"
  release_arn = "${local.state_arn}/project2/app/production-releases/*"

  state_read = {
    Effect   = "Allow"
    Action   = ["s3:GetObject"]
    Resource = ["${local.state_arn}/${local.state_key}"]
  }

  state_list = {
    Effect   = "Allow"
    Action   = ["s3:ListBucket"]
    Resource = local.state_arn
    Condition = {
      StringLike = { "s3:prefix" = ["${local.state_key}*", "env:/"] }
    }
  }

  workload_read = {
    Effect = "Allow"
    Action = [
      "ec2:DescribeSecurityGroups", "ec2:DescribeSubnets", "ec2:DescribeVpcs", "ec2:DescribeVpcAttribute",
      "ecs:DescribeClusters", "ecs:DescribeExpressGatewayService",
      "ecs:DescribeServices", "ecs:DescribeServiceDeployments", "ecs:DescribeServiceRevisions",
      "ecs:ListServiceDeployments", "ecs:ListTagsForResource"
    ]
    Resource  = "*"
    Condition = { StringEquals = { "aws:RequestedRegion" = "us-east-2" } }
  }
}

resource "aws_iam_role" "plan" {
  name               = "project2-production-app-plan"
  assume_role_policy = data.aws_iam_role.iac_plan.assume_role_policy
}

resource "aws_iam_role" "deploy" {
  name               = "project2-production-app-deploy"
  assume_role_policy = local.app_trust

  lifecycle {
    precondition {
      condition     = local.app_trust != data.aws_iam_role.iac_apply.assume_role_policy
      error_message = "The existing production apply role must trust the production environment before its trust can be scoped to production-app."
    }
  }
}

resource "aws_iam_role_policy" "plan" {
  role = aws_iam_role.plan.name
  name = "plan-app-release"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [local.state_list, local.state_read, local.workload_read,
      { Effect = "Allow", Action = "ecr:DescribeImages", Resource = local.ecr_arn },
      { Effect = "Allow", Action = "s3:PutObject", Resource = local.plans_arn },
      { Effect = "Allow", Action = "s3:GetObject", Resource = local.release_arn }
    ]
  })
}

resource "aws_iam_role_policy" "deploy" {
  role = aws_iam_role.deploy.name
  name = "apply-app-release"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [local.state_list, local.state_read, local.workload_read,
      { Effect = "Allow", Action = "s3:PutObject", Resource = ["${local.state_arn}/${local.state_key}", local.release_arn] },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"], Resource = "${local.state_arn}/${local.state_key}.tflock" },
      { Effect = "Allow", Action = "s3:GetObject", Resource = local.plans_arn },
      {
        Effect   = "Allow"
        Action   = ["ecs:CreateExpressGatewayService", "ecs:UpdateExpressGatewayService", "ecs:TagResource", "ecs:UntagResource"]
        Resource = local.service_arn
      },
      {
        Effect   = "Allow"
        Action   = ["ecs:RegisterTaskDefinition", "ecs:TagResource"]
        Resource = "${local.ecs_arn}:task-definition/${local.name}*:*"
      },
      {
        Effect   = "Allow"
        Action   = "ecs:CreateCluster"
        Resource = "${local.ecs_arn}:cluster/${local.name}"
      },
      {
        Effect   = "Allow"
        Action   = "ecs:CreateGateway"
        Resource = "${local.ecs_arn}:gateway/*"
      },
      {
        Effect    = "Allow"
        Action    = "ecs:AssociateGatewayWithCluster"
        Resource  = "${local.ecs_arn}:gateway/*"
        Condition = { ArnEquals = { "ecs:cluster" = "${local.ecs_arn}:cluster/${local.name}" } }
      },
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = aws_iam_role.execution.arn
        Condition = { StringEquals = { "iam:PassedToService" = ["ecs-tasks.amazonaws.com", "ecs.amazonaws.com"] } }
      },
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = aws_iam_role.express.arn
        Condition = { StringEquals = { "iam:PassedToService" = "ecs.amazonaws.com" } }
      }
    ]
  })
}

resource "aws_iam_role" "execution" {
  name = "${local.name}-execution"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "execution" {
  role = aws_iam_role.execution.name
  name = "pull-image-and-write-app-logs"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      {
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
        Resource = local.ecr_arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${trimsuffix(aws_cloudwatch_log_group.app.arn, ":*")}:log-stream:*"
      }
    ]
  })
}

resource "aws_iam_role" "express" {
  name = "${local.name}-express"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "express" {
  role       = aws_iam_role.express.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSInfrastructureRoleforExpressGatewayServices"
}
