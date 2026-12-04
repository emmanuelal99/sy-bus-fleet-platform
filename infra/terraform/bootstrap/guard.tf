# Safety check: stop if the credentials point at the wrong AWS account.
# Why: the landing zone keeps the management account separate; this project
# must only ever be created in the developer account.
check "correct_account" {
  assert {
    condition     = data.aws_caller_identity.current.account_id == var.expected_account_id
    error_message = "Wrong AWS account. Log in to the developer account and try again."
  }
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  name       = "bus-fleet"
}
