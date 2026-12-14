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
  description = "How long to keep VPC flow logs and container logs."
  type        = number
  default     = 30
}

# ---------------------------------------------------------------------------
# Phase 4: ECS services
# ---------------------------------------------------------------------------

variable "seed_image_tag" {
  description = "Image tag Terraform uses when it first creates each task definition. After that, the deploy pipeline sets the image, so Terraform never changes it again."
  type        = string
  default     = "initial"
}

variable "task_cpu" {
  description = "CPU units per task (256 = 0.25 vCPU, the smallest Fargate size)."
  type        = number
  default     = 256
}

variable "task_memory" {
  description = "Memory per task in MiB (512 is the smallest size allowed with 0.25 vCPU)."
  type        = number
  default     = 512
}

variable "api_min_tasks" {
  description = "Fewest Fleet API tasks. 1 keeps cost low; 2 would keep one task in each Availability Zone."
  type        = number
  default     = 1
}

variable "api_max_tasks" {
  description = "Most Fleet API tasks autoscaling may start. A hard cost cap during load tests."
  type        = number
  default     = 6

  validation {
    condition     = var.api_max_tasks >= 1 && var.api_max_tasks <= 10
    error_message = "Keep the API between 1 and 10 tasks."
  }
}

variable "api_cpu_target" {
  description = "Average CPU % that autoscaling tries to keep the API tasks at."
  type        = number
  default     = 60
}

variable "api_requests_per_task_target" {
  description = "Requests per task per minute that autoscaling aims for. A starting value: tune it with the k6 results in Phase 7."
  type        = number
  default     = 3000
}

variable "poll_seconds" {
  description = "How often the collector asks BODS for new positions."
  type        = number
  default     = 30
}
