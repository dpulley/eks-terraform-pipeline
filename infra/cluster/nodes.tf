# Worker nodes: one EKS managed node group in the private subnets.

data "aws_iam_policy_document" "node_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "${var.project}-node"
  assume_role_policy = data.aws_iam_policy_document.node_assume.json
}

# Two permissions only: join the cluster, and pull images. PullOnly replaces
# the older ReadOnly policy, which can also list and describe every repository
# in the account. The CNI policy is deliberately absent; aws-node gets it
# through IRSA (irsa.tf).
resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly",
  ])

  role       = aws_iam_role.node.name
  policy_arn = each.value
}

# EKS still supplies the AMI and the bootstrap user data. The launch template
# only changes two things.
resource "aws_launch_template" "node" {
  name_prefix = "${var.project}-node-"

  # 1. IMDSv2 only, with a hop limit of 1. A pod sits one network hop further
  #    from the metadata service than the node does, so the session token
  #    IMDSv2 requires never makes it back to a pod. Pods cannot read the
  #    node role's credentials. Without this, a pod could skip IRSA and act as
  #    the node.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # 2. Encrypt the root volume, whatever the account's EBS default is.
  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }
}

resource "aws_eks_node_group" "default" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "default"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = module.vpc.private_subnets

  ami_type       = "AL2023_x86_64_STANDARD"
  capacity_type  = var.node_capacity_type
  instance_types = var.node_instance_types

  launch_template {
    id      = aws_launch_template.node.id
    version = aws_launch_template.node.latest_version
  }

  # Fixed size. There is no Cluster Autoscaler or Karpenter in this project.
  scaling_config {
    desired_size = var.node_count
    min_size     = var.node_count
    max_size     = var.node_count
  }

  # Node updates (new AMI, launch template change) replace one node at a
  # time. EKS drains each one and honors PodDisruptionBudgets while it does.
  update_config {
    max_unavailable = 1
  }

  depends_on = [
    aws_iam_role_policy_attachment.node,
    aws_eks_addon.vpc_cni,
    aws_eks_addon.kube_proxy,
  ]
}
