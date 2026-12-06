# What the CI deploy role may do inside Kubernetes. Its IAM policy (bootstrap
# stack) only lets it find the cluster. This access entry maps it to EKS's
# built-in edit policy, scoped to the app's namespace: it can manage
# Deployments, Services, and the like there, but cannot touch other
# namespaces, create namespaces, or change RBAC.

data "aws_iam_role" "github_deploy" {
  name = "${var.project}-github-deploy"
}

resource "aws_eks_access_entry" "github_deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = data.aws_iam_role.github_deploy.arn
}

resource "aws_eks_access_policy_association" "github_deploy" {
  cluster_name  = aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.github_deploy.principal_arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"

  access_scope {
    type       = "namespace"
    namespaces = [var.app_namespace]
  }
}
