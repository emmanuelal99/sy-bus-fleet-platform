variable "region" {
  type    = string
  default = "eu-west-2"
}

variable "availability_zones" {
  description = "The two Availability Zones to use, listed explicitly so they never change by surprise."
  type        = list(string)
  default     = ["eu-west-2a", "eu-west-2b"]
}

variable "vpc_cidr" {
  description = "Address range for the VPC. Must not overlap any other VPC in the account (check with: aws ec2 describe-vpcs)."
  type        = string
  default     = "10.20.0.0/16"
}

variable "log_retention_days" {
  description = "How long to keep VPC flow logs."
  type        = number
  default     = 30
}
