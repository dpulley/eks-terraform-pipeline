# These values go into the GitHub repository's settings once, after the first
# apply. The README has the exact `gh` commands.

output "state_bucket" {
  description = "Bucket for the cluster stack's state. GitHub variable TF_STATE_BUCKET, and the bucket passed to terraform init in infra/cluster."
  value       = aws_s3_bucket.state.bucket
}

output "ecr_repository_url" {
  description = "Where CI pushes images."
  value       = aws_ecr_repository.app.repository_url
}

output "plan_role_arn" {
  description = "GitHub secret AWS_PLAN_ROLE_ARN."
  value       = aws_iam_role.plan.arn
}

output "push_role_arn" {
  description = "GitHub secret AWS_PUSH_ROLE_ARN."
  value       = aws_iam_role.push.arn
}

output "deploy_role_arn" {
  description = "GitHub secret AWS_DEPLOY_ROLE_ARN."
  value       = aws_iam_role.deploy.arn
}
