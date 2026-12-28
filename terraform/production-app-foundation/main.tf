terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.43"
    }
  }

  backend "s3" {}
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

locals {
  account_id = "490084508871"
  name       = "project2-production-app"
  vpc_cidr   = "10.42.0.0/16"
  ecs_arn    = "arn:aws:ecs:us-east-2:${local.account_id}"
  state_arn  = "arn:aws:s3:::project2-tfstate-${local.account_id}-us-east-2"
  state_key  = "project2/app/production.tfstate"
}

data "aws_availability_zones" "available" {
  state = "available"
}

resource "aws_vpc" "app" {
  cidr_block           = local.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = local.name }
}

resource "aws_internet_gateway" "app" {
  vpc_id = aws_vpc.app.id
}

resource "aws_subnet" "public" {
  for_each = {
    for index, zone in slice(sort(data.aws_availability_zones.available.names), 0, 3) :
    zone => cidrsubnet(local.vpc_cidr, 8, index)
  }

  vpc_id                  = aws_vpc.app.id
  availability_zone       = each.key
  cidr_block              = each.value
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.name}-${each.key}", Tier = "public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.app.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.app.id
  }
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

resource "aws_ecs_cluster" "app" {
  name = local.name
}

resource "aws_ecs_cluster_capacity_providers" "app" {
  cluster_name       = aws_ecs_cluster.app.name
  capacity_providers = ["FARGATE"]
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${local.name}"
  retention_in_days = 30
}
