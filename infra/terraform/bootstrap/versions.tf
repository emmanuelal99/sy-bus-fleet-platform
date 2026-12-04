terraform {
  required_version = ">= 1.11" # 1.11+ supports S3 state locking without DynamoDB

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Bucket name is passed with -backend-config so the account ID stays out of Git.
  backend "s3" {
    key          = "bootstrap/terraform.tfstate"
    region       = "eu-west-2"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  # Hard stop: refuse to run against any account except Dev.
  allowed_account_ids = [var.expected_account_id]

  # Every resource gets these tags automatically.
  default_tags {
    tags = {
      Project   = "BusFleet"
      Owner     = "Emmy"
      Env       = "Dev"
      ManagedBy = "Terraform"
      Layer     = "Bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}