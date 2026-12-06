# IRSA: IAM Roles for Service Accounts. It is the same OIDC federation that
# GitHub Actions uses to reach AWS (bootstrap/github-oidc.tf), pointed at a
# different issuer:
#
#   1. The cluster has its own OIDC issuer, and Kubernetes signs a token for
#      each pod's service account.
#   2. IAM is told to trust that issuer (the provider below).
#   3. Each role trusts exactly one service account, by its sub claim.
#   4. EKS injects the token and role ARN into pods that run as that service
#      account, and the AWS SDK trades them for credentials with
#      sts:AssumeRoleWithWebIdentity.

resource "aws_iam_openid_connect_provider" "eks" {
  url            = aws_eks_cluster.this.identity[0].oidc[0].issuer
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  oidc_issuer = replace(aws_eks_cluster.this.identity[0].oidc[0].issuer, "https://", "")

  # Role name suffix => the one service account allowed to assume it.
  irsa_service_accounts = {
    vpc-cni = "system:serviceaccount:kube-system:aws-node"
    app     = "system:serviceaccount:${var.app_namespace}:${var.app_service_account}"
  }
}

data "aws_iam_policy_document" "irsa_trust" {
  for_each = local.irsa_service_accounts

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.eks.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:sub"
      values   = [each.value]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_issuer}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# ---------------------------------------------------------------------------
# The VPC CNI attaches network interfaces and hands out pod IPs, which takes
# EC2 network-admin permissions. Giving aws-node its own role keeps those
# permissions off the node role, which everything on the node can reach.
# ---------------------------------------------------------------------------

resource "aws_iam_role" "vpc_cni" {
  name               = "${var.project}-vpc-cni"
  assume_role_policy = data.aws_iam_policy_document.irsa_trust["vpc-cni"].json
}

resource "aws_iam_role_policy_attachment" "vpc_cni" {
  role       = aws_iam_role.vpc_cni.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy"
}

# ---------------------------------------------------------------------------
# The sample app reads one SSM parameter at startup. That read is the proof
# that IRSA works end to end: if any link above is wrong, the app cannot start,
# the pod never turns ready, and the deploy rolls back.
# ---------------------------------------------------------------------------

resource "aws_ssm_parameter" "greeting" {
  name  = "/${var.project}/greeting"
  type  = "String"
  value = "Hello from EKS. This text came from SSM Parameter Store, read with IRSA credentials."
}

resource "aws_iam_role" "app" {
  name               = "${var.project}-app"
  assume_role_policy = data.aws_iam_policy_document.irsa_trust["app"].json
}

data "aws_iam_policy_document" "app" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.greeting.arn]
  }
}

resource "aws_iam_role_policy" "app" {
  name   = "read-greeting"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app.json
}
