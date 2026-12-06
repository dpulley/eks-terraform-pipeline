variable "region" {
  description = "AWS region. Must match the bootstrap stack."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Name prefix. Must match the bootstrap stack, which built the deploy role's permissions from the same cluster name."
  type        = string
  default     = "eks-terraform-pipeline"
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version. Pick one that is in standard support; the README links the EKS version calendar."
  type        = string
  default     = "1.37"
}

variable "vpc_cidr" {
  description = "Address range for the VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "node_instance_types" {
  description = "Instance types for the managed node group."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_capacity_type" {
  description = "ON_DEMAND, or SPOT, which usually costs well under half as much but can be interrupted with two minutes' notice."
  type        = string
  default     = "ON_DEMAND"

  validation {
    condition     = contains(["ON_DEMAND", "SPOT"], var.node_capacity_type)
    error_message = "node_capacity_type must be ON_DEMAND or SPOT."
  }
}

variable "node_count" {
  description = "Number of worker nodes. Two lets the app's two replicas run in different zones."
  type        = number
  default     = 2
}

variable "app_namespace" {
  description = "Namespace the sample app runs in. Must match k8s/namespace.yaml."
  type        = string
  default     = "hello"
}

variable "app_service_account" {
  description = "Service account the sample app runs as. Must match serviceAccount.name in the Helm chart."
  type        = string
  default     = "hello"
}
