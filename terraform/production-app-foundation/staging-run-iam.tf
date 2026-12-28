locals {
  staging_cluster_arn = "${local.ecs_arn}:cluster/project2-stage-*-*"
  staging_service_arn = "${local.ecs_arn}:service/project2-stage-*-*/project2-stage-*-*"
  staging_workloads   = [local.staging_cluster_arn, local.staging_service_arn]
  staging_state_path  = "project2/app/staging-runs/*-*.tfstate"
  staging_state_arn   = "${local.state_arn}/${local.staging_state_path}"
  staging_task_roles  = ["arn:aws:iam::${local.account_id}:role/project2-ecs-task-execution", "arn:aws:iam::${local.account_id}:role/project2-ecs-express-infrastructure"]

  # The workflow uses its run ID and attempt as both the session name and the
  # resource owner tag. IAM substitutes these tag values when authorizing writes.
  staging_requested_name = "project2-stage-$${aws:RequestTag/Project2Run}"
  staging_owned_name     = "project2-stage-$${aws:ResourceTag/Project2Run}"
  staging_requested_workloads = [
    "${local.ecs_arn}:cluster/${local.staging_requested_name}",
    "${local.ecs_arn}:service/${local.staging_requested_name}/${local.staging_requested_name}"
  ]
  staging_owned_workloads = [
    "${local.ecs_arn}:cluster/${local.staging_owned_name}",
    "${local.ecs_arn}:service/${local.staging_owned_name}/${local.staging_owned_name}"
  ]
}

resource "aws_iam_role" "staging_run" {
  name               = "project2-github-actions-staging-run"
  assume_role_policy = data.aws_iam_role.iac_plan.assume_role_policy
}

resource "aws_iam_role_policy" "staging_run" {
  role = aws_iam_role.staging_run.name
  name = "manage-run-owned-staging"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = local.state_arn
        Condition = {
          StringLike = { "s3:prefix" = ["${local.staging_state_path}*", "env:/"] }
        }
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = local.staging_state_arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${local.staging_state_arn}.tflock"
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:CreateCluster", "ecs:CreateExpressGatewayService"
        ]
        Resource = local.staging_requested_workloads
        Condition = {
          StringEquals = { "aws:userid" = "${aws_iam_role.staging_run.unique_id}:$${aws:RequestTag/Project2Run}" }
        }
      },
      {
        Effect   = "Allow"
        Action   = "ecs:TagResource"
        Resource = local.staging_requested_workloads
        Condition = {
          StringEquals = {
            "aws:userid"       = "${aws_iam_role.staging_run.unique_id}:$${aws:RequestTag/Project2Run}"
            "ecs:CreateAction" = ["CreateCluster", "CreateExpressGatewayService", "CreateService"]
          }
        }
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:DeleteCluster", "ecs:UpdateExpressGatewayService", "ecs:DeleteExpressGatewayService"
        ]
        Resource = local.staging_owned_workloads
        Condition = {
          StringEquals = { "aws:userid" = "${aws_iam_role.staging_run.unique_id}:$${aws:ResourceTag/Project2Run}" }
        }
      },
      {
        Effect = "Allow"
        Action = [
          "ecs:DescribeClusters", "ecs:DescribeExpressGatewayService", "ecs:DescribeServices",
          "ecs:ListServiceDeployments", "ecs:ListTagsForResource"
        ]
        Resource = local.staging_workloads
      },
      {
        Effect = "Allow"
        Action = ["ecs:DescribeServiceDeployments", "ecs:DescribeServiceRevisions"]
        Resource = [
          local.staging_service_arn,
          "${local.ecs_arn}:service-deployment/project2-stage-*-*/project2-stage-*-*/*",
          "${local.ecs_arn}:service-revision/project2-stage-*-*/project2-stage-*-*/*"
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["ecs:ListServices", "ecs:ListTasks"]
        Resource = "*"
        Condition = {
          ArnLike = { "ecs:cluster" = local.staging_cluster_arn }
        }
      },
      {
        Effect   = "Allow"
        Action   = "ecs:DescribeTasks"
        Resource = "${local.ecs_arn}:task/project2-stage-*-*/*"
      },
      {
        Effect   = "Allow"
        Action   = ["ecs:RegisterTaskDefinition", "ecs:TagResource"]
        Resource = "${local.ecs_arn}:task-definition/project2-stage-*-*:*"
      },
      {
        Effect   = "Allow"
        Action   = "ecs:CreateGateway"
        Resource = "${local.ecs_arn}:gateway/*"
      },
      {
        Effect   = "Allow"
        Action   = "ecs:AssociateGatewayWithCluster"
        Resource = "${local.ecs_arn}:gateway/*"
        Condition = {
          ArnLike = { "ecs:cluster" = local.staging_cluster_arn }
        }
      },
      {
        Effect   = "Allow"
        Action   = "iam:GetRole"
        Resource = local.staging_task_roles
      },
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = local.staging_task_roles[0]
        Condition = { StringEquals = { "iam:PassedToService" = ["ecs-tasks.amazonaws.com", "ecs.amazonaws.com"] } }
      },
      {
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = local.staging_task_roles[1]
        Condition = { StringEquals = { "iam:PassedToService" = "ecs.amazonaws.com" } }
      }
    ]
  })
}
