# The real cost risk in this project is forgetting to run `terraform destroy`.
# A running cluster costs about $6 a day, so this emails a warning well before
# a forgotten one gets expensive.
#
# The budget covers the whole account rather than filtering on the Project
# tag. Tag filters only work after the tag is activated as a cost allocation
# tag in the billing console, and the point is to catch anything left running.

resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Actual spend passed half the budget.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_alert_email]
  }

  # AWS projects that the month will end over budget.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_alert_email]
  }
}
