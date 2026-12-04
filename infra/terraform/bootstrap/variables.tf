variable "region" {
  description = "AWS region for everything in this project."
  type        = string
  default     = "eu-west-2"
}

variable "expected_account_id" {
  description = "Your landing zone DEVELOPER account ID. Terraform refuses to run anywhere else."
  type        = string
}

variable "github_repository" {
  description = "GitHub repo allowed to use the roles, as owner/name."
  type        = string
  default     = "emmanuelal99/sy-bus-fleet-platform"
}

variable "budget_limit_usd" {
  description = "Monthly budget in US dollars (AWS Budgets only uses USD)."
  type        = number
  default     = 40
}

variable "budget_emails" {
  description = "Email addresses that receives budget alerts."
  type        = list(string)

  validation {
    condition     = length(var.budget_emails) >= 1 && length(var.budget_emails) <= 10
    error_message = "Give between 1 and 10 email addresses."
  }
}

variable "create_oidc_provider" {
  description = "Set to false if this account already has a GitHub OIDC provider."
  type        = bool
  default     = true
}
