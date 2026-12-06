output "cluster_name" {
  value = aws_eks_cluster.this.name
}

output "configure_kubectl" {
  description = "Run this after apply to point kubectl at the new cluster."
  value       = "aws eks update-kubeconfig --name ${aws_eks_cluster.this.name} --region ${var.region}"
}

output "app_role_arn" {
  description = "IAM role the app's service account assumes through IRSA."
  value       = aws_iam_role.app.arn
}

output "greeting_parameter" {
  description = "SSM parameter the app reads at startup."
  value       = aws_ssm_parameter.greeting.name
}
