output "state_bucket" {
  description = "Put this name in the backend blocks of every layer."
  value       = aws_s3_bucket.tfstate.bucket
}

output "tf_plan_role_arn" {
  description = "GitHub repository variable TF_PLAN_ROLE_ARN."
  value       = aws_iam_role.tf_plan.arn
}

output "tf_apply_role_arn" {
  description = "GitHub repository variable TF_APPLY_ROLE_ARN."
  value       = aws_iam_role.tf_apply.arn
}

output "workload_boundary_arn" {
  description = "Every role the app layer creates must use this permissions boundary."
  value       = aws_iam_policy.workload_boundary.arn
}
