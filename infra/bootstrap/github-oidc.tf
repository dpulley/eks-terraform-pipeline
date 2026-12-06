# GitHub Actions gets AWS credentials by trading the short-lived OIDC token
# GitHub issues to each job for a role session (sts:AssumeRoleWithWebIdentity).
# No access keys are stored in GitHub, so there is nothing to rotate or leak.
#
# There are three roles, one per kind of job. Their trust policies are
# identical except for the "sub" claim, which pins the repository and the
# event allowed to assume each role.

data "aws_caller_identity" "current" {}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  repo = "${var.github_owner}/${var.github_repo}"

  # Built from names rather than referenced, because the cluster and its
  # Kubernetes access live in the cluster stack, which comes and goes.
  cluster_arn = "arn:aws:eks:${var.region}:${data.aws_caller_identity.current.account_id}:cluster/${var.project}"

  # Who may assume each role, as GitHub writes it in the token's sub claim.
  github_subjects = {
    # Terraform plan: pull requests, and pushes to main. GitHub does not issue
    # OIDC tokens to pull requests opened from forks, so this does not open
    # the role to outside contributors.
    plan = [
      "repo:${local.repo}:pull_request",
      "repo:${local.repo}:ref:refs/heads/main",
    ]
    # Image push: only code that has merged to main.
    push = ["repo:${local.repo}:ref:refs/heads/main"]
    # Deploy: only jobs that declare `environment: dev`. GitHub enforces that
    # environment's rules (allowed branches, reviewers) before the job starts.
    deploy = ["repo:${local.repo}:environment:dev"]
  }
}

data "aws_iam_policy_document" "github_trust" {
  for_each = local.github_subjects

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
  }
}

# ---------------------------------------------------------------------------
# plan: read-only. Runs `terraform plan` for the cluster stack.
# ---------------------------------------------------------------------------

resource "aws_iam_role" "plan" {
  name               = "${var.project}-github-plan"
  assume_role_policy = data.aws_iam_policy_document.github_trust["plan"].json
}

data "aws_iam_policy_document" "plan" {
  # Read the cluster stack's state. CI plans run with -lock=false, so the role
  # needs no write access to the lock file, and a CI plan can never block or
  # race an apply.
  statement {
    sid       = "ReadClusterState"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.state.arn}/cluster/terraform.tfstate"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }

  # Refresh the resource types the cluster stack manages. If a new resource
  # type makes plan fail with AccessDenied, the error names the missing action.
  statement {
    sid = "DescribeClusterStackResources"
    actions = [
      "ec2:Describe*",
      "eks:Describe*",
      "eks:List*",
      "iam:Get*",
      "iam:List*",
      "ssm:DescribeParameters",
    ]
    resources = ["*"]
  }

  # Parameter values are data, so reads are limited to this project's path.
  statement {
    sid = "ReadProjectParameters"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:ListTagsForResource",
    ]
    resources = ["arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${var.project}/*"]
  }
}

resource "aws_iam_role_policy" "plan" {
  name   = "terraform-plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
}

# ---------------------------------------------------------------------------
# push: write images to one ECR repository.
# ---------------------------------------------------------------------------

resource "aws_iam_role" "push" {
  name               = "${var.project}-github-push"
  assume_role_policy = data.aws_iam_policy_document.github_trust["push"].json
}

data "aws_iam_policy_document" "push" {
  # GetAuthorizationToken has no resource-level permissions. AWS requires "*".
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PushToOneRepository"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "push" {
  name   = "push-image"
  role   = aws_iam_role.push.id
  policy = data.aws_iam_policy_document.push.json
}

# ---------------------------------------------------------------------------
# deploy: find the cluster and confirm the image exists. What this role may do
# inside Kubernetes is granted separately, by an EKS access entry in the
# cluster stack (infra/cluster/access.tf): edit rights in one namespace.
# ---------------------------------------------------------------------------

resource "aws_iam_role" "deploy" {
  name               = "${var.project}-github-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_trust["deploy"].json
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "FindCluster"
    actions   = ["eks:DescribeCluster"]
    resources = [local.cluster_arn]
  }

  statement {
    sid       = "CheckImageExists"
    actions   = ["ecr:DescribeImages"]
    resources = [aws_ecr_repository.app.arn]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}
