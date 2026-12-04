terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State lives in the bucket created by the bootstrap layer.
  # The bucket name is passed in at `terraform init` (see Phase 3, step 8),
  # so your account ID is not written into the repo.
  backend "s3" {
    key          = "app/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true # S3 lock file stops two runs changing things at once
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "BusFleet"
      Owner     = "Emmy"
      Env       = "Dev"
      ManagedBy = "Terraform"
      Layer     = "App"
    }
  }
}

data "aws_caller_identity" "current" {}
locals {
  name         = "bus-fleet"
  azs          = var.availability_zones
  boundary_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${local.name}-workload-boundary"
}
