# Holds the BODS API key. Terraform creates the empty secret only.
# The value is added by hand with the AWS CLI (Phase 3, step 13), so the key
# never appears in the code, in the plan output or in the Terraform state.
resource "aws_secretsmanager_secret" "bods_api_key" {
  #checkov:skip=CKV2_AWS_57:BODS keys can't be rotated automatically; rotate by hand from the BODS website if it leaks.
  #checkov:skip=CKV_AWS_149:Encrypted with the AWS managed key; a customer managed key is a future improvement.
  name                    = "${local.name}/bods-api-key"
  description             = "BODS API key used by the collector"
  recovery_window_in_days = 7
}
