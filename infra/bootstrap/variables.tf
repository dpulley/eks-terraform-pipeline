variable "region" {
  description = "AWS region for everything in this project. The cluster stack and the GitHub AWS_REGION variable must use the same one."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Name prefix for every resource. The cluster stack and both workflows derive role, cluster, and repository names from it."
  type        = string
  default     = "eks-terraform-pipeline"
}

variable "github_owner" {
  description = "GitHub user or organization that owns the repository. Case-sensitive, because it is matched against the sub claim of GitHub's OIDC token."
  type        = string
}

variable "github_repo" {
  description = "GitHub repository name."
  type        = string
  default     = "eks-terraform-pipeline"
}

variable "budget_alert_email" {
  description = "Address AWS Budgets emails when spending crosses the thresholds in budget.tf. Set it in terraform.tfvars, which is gitignored."
  type        = string
  sensitive   = true
}

variable "monthly_budget_usd" {
  description = "Monthly cost budget for the whole account, in US dollars. A forgotten cluster costs about $6 a day, so the default trips within days."
  type        = number
  default     = 20
}
