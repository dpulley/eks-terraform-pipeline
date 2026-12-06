# The EKS control plane. AWS runs it across its own zones; this account pays
# $0.10 an hour for it whether or not anything is scheduled.

data "aws_iam_policy_document" "cluster_assume" {
  statement {
    actions = ["sts:AssumeRole", "sts:TagSession"]

    principals {
      type        = "Service"
      identifiers = ["eks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  name               = "${var.project}-cluster"
  assume_role_policy = data.aws_iam_policy_document.cluster_assume.json
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_eks_cluster" "this" {
  name     = var.project
  version  = var.kubernetes_version
  role_arn = aws_iam_role.cluster.arn

  vpc_config {
    subnet_ids = module.vpc.private_subnets

    # Nodes reach the API server privately, inside the VPC. The public
    # endpoint stays on because GitHub-hosted runners have no fixed IP to
    # allow-list. Every request still needs an IAM identity that has an access
    # entry. Production would turn the public endpoint off and deploy from a
    # runner inside the VPC.
    endpoint_private_access = true
    endpoint_public_access  = true
  }

  access_config {
    # Access entries (an EKS API) decide who may use the cluster, instead of
    # the older aws-auth ConfigMap inside it.
    authentication_mode = "API"

    # Whoever runs `terraform apply` becomes cluster admin. Applies only ever
    # run from a workstation, never from CI, so that is the person at the
    # keyboard. The grant lives in EKS, not in Terraform state.
    bootstrap_cluster_creator_admin_permissions = true
  }

  # Start the cluster with no networking add-ons at all. The managed add-ons
  # below install them, so every component is declared here, and the order
  # they install in is explicit.
  bootstrap_self_managed_addons = false

  # New clusters default to EXTENDED support, which bills $0.60 an hour (six
  # times the standard rate) once a version ages out of standard support.
  # STANDARD upgrades the control plane at that point instead.
  upgrade_policy {
    support_type = "STANDARD"
  }

  depends_on = [aws_iam_role_policy_attachment.cluster]
}

# ---------------------------------------------------------------------------
# Managed add-ons. The cluster starts with no pod networking, so order matters:
#   1. vpc-cni and kube-proxy first. Both are DaemonSets, which install fine
#      with zero nodes.
#   2. The node group (nodes.tf) waits for them. Nodes only report Ready once
#      the CNI is running on them.
#   3. CoreDNS last. It is a Deployment, and its pods need nodes to run on.
# Add-on versions are left unset, so EKS installs its default version for the
# cluster's Kubernetes version.
# ---------------------------------------------------------------------------

resource "aws_eks_addon" "vpc_cni" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "vpc-cni"

  # aws-node, the CNI's DaemonSet, gets AWS permissions through IRSA (irsa.tf)
  # instead of from the node role.
  service_account_role_arn = aws_iam_role.vpc_cni.arn

  depends_on = [aws_iam_role_policy_attachment.vpc_cni]
}

resource "aws_eks_addon" "kube_proxy" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "kube-proxy"
}

resource "aws_eks_addon" "coredns" {
  cluster_name = aws_eks_cluster.this.name
  addon_name   = "coredns"

  depends_on = [aws_eks_node_group.default]
}
