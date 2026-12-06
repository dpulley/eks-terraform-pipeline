# tflint catches what `terraform validate` cannot: unused declarations,
# missing version pins, and AWS-specific mistakes such as an instance type
# that does not exist. Run from the repo root:
#   tflint --init
#   tflint --recursive --config "<absolute path to this file>"

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
