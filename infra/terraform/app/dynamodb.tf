resource "aws_dynamodb_table" "bus_positions" {
  #checkov:skip=CKV_AWS_119:Encrypted with the AWS owned key; the data is public bus positions, so a customer managed key adds cost without benefit.
  name         = "bus_positions"
  billing_mode = "PAY_PER_REQUEST" # pay only for what is used
  hash_key     = "vehicle_id"

  attribute {
    name = "vehicle_id"
    type = "S"
  }

  ttl {
    attribute_name = "expires_at" # buses that stop reporting are deleted automatically
    enabled        = true
  }

  point_in_time_recovery {
    enabled = true # can restore the table to any second in the last 35 days
  }

  deletion_protection_enabled = false # the app layer is meant to be destroyable
}
