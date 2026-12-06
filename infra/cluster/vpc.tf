# Network: two availability zones (the EKS minimum), private subnets for the
# nodes, public subnets that hold only the NAT gateway.
#
# The VPC comes from the community module because it is commodity plumbing.
# EKS itself (eks.tf, nodes.tf, irsa.tf) is written resource by resource.

data "aws_availability_zones" "available" {
  state = "available"

  # EKS cannot place a control plane in this us-east-1 zone. Zone letters map
  # to different physical zones in each account, so the filter uses the ID.
  exclude_zone_ids = ["use1-az3"]

  # Regular zones only, no Local Zones.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.9"

  name = var.project
  cidr = var.vpc_cidr
  azs  = local.azs

  # The VPC CNI gives every pod a real VPC address, so the private subnets are
  # sized for pods, not just nodes: two /20s, 4,096 addresses each.
  private_subnets = [for i in range(length(local.azs)) : cidrsubnet(var.vpc_cidr, 4, i)]
  public_subnets  = [for i in range(length(local.azs)) : cidrsubnet(var.vpc_cidr, 8, 48 + i)]

  # Nodes in private subnets need a way out to pull images and reach AWS APIs.
  # One NAT gateway instead of one per zone: if its zone fails, the other
  # zone's nodes lose outbound access. That trade saves about $33 a month and
  # is fine for a cluster that lives for an hour.
  enable_nat_gateway = true
  single_nat_gateway = true

  # The cluster's private API endpoint resolves through VPC DNS.
  enable_dns_support   = true
  enable_dns_hostnames = true
}
