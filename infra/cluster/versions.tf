terraform {
  required_version = "~> 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # State lives in the bucket the bootstrap stack created. The bucket name and
  # region are passed at init time (see README), so this file stays the same
  # for anyone who forks the repo:
  #   terraform init -backend-config="bucket=<state bucket>" -backend-config="region=us-east-1"
  #
  # use_lockfile takes the state lock with an S3 conditional write. It replaced
  # the DynamoDB lock table, which Terraform has deprecated.
  backend "s3" {
    key          = "cluster/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Stack     = "cluster"
      ManagedBy = "terraform"
    }
  }
}
