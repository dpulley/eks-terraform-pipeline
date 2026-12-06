terraform {
  required_version = "~> 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # No backend block on purpose. This stack creates the S3 bucket that the
  # cluster stack keeps its state in, so its own state cannot live there yet.
  # It stays in a local terraform.tfstate (gitignored). The README covers why
  # that is acceptable for a handful of near-free resources.
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = var.project
      Stack     = "bootstrap"
      ManagedBy = "terraform"
    }
  }
}
