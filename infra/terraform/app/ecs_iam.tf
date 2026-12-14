# IAM roles for the ECS tasks.
#
# ECS uses two kinds of role, and keeping them separate is least privilege:
#   - EXECUTION role: used by ECS itself, BEFORE your code runs, to pull the
#     image, create the log stream and fetch the BODS secret.
#   - TASK role: used by YOUR code while it runs (the AWS SDK picks it up
#     automatically). One per service, so the API can only read the table
#     and the collector can only write to it.
#
# Every role carries the workload boundary from Phase 3. The apply role
# cannot create a role without it, and the boundary caps what any of these
# roles could ever be given.

# Only ECS tasks in this account may use these roles.
# aws:SourceAccount stops another account's ECS from using them
# (the "confused deputy" problem).
data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# ---------------------------------------------------------------------------
# Execution role (shared by both services)
# ---------------------------------------------------------------------------
resource "aws_iam_role" "ecs_execution" {
  name                 = "${local.name}-ecs-execution"
  assume_role_policy   = data.aws_iam_policy_document.ecs_tasks_trust.json
  permissions_boundary = local.boundary_arn
}

data "aws_iam_policy_document" "ecs_execution" {
  # Logging in to ECR has no resource-level control in AWS, so it must be "*".
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  # Pull images from this project's two repositories only.
  statement {
    sid = "PullProjectImages"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
    ]
    resources = [for r in aws_ecr_repository.service : r.arn]
  }
  # Write container logs to this project's log groups only.
  statement {
    sid       = "WriteProjectLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = [for g in aws_cloudwatch_log_group.service : "${g.arn}:*"]
  }
  # Read the BODS key so ECS can inject it into the collector at start-up.
  statement {
    sid       = "ReadBodsSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.bods_api_key.arn]
  }
}

resource "aws_iam_role_policy" "ecs_execution" {
  name   = "pull-log-secret"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution.json
}

# ---------------------------------------------------------------------------
# Task role: Fleet API (read only)
# ---------------------------------------------------------------------------
resource "aws_iam_role" "api_task" {
  name                 = "${local.name}-ecs-api-task"
  assume_role_policy   = data.aws_iam_policy_document.ecs_tasks_trust.json
  permissions_boundary = local.boundary_arn
}

data "aws_iam_policy_document" "api_task" {
  statement {
    sid = "ReadBusPositions"
    actions = [
      "dynamodb:DescribeTable", # /health checks the table answers
      "dynamodb:GetItem",       # /buses/{vehicle_id}
      "dynamodb:Scan",          # /buses
    ]
    resources = [aws_dynamodb_table.bus_positions.arn]
  }
}

resource "aws_iam_role_policy" "api_task" {
  name   = "read-bus-positions"
  role   = aws_iam_role.api_task.id
  policy = data.aws_iam_policy_document.api_task.json
}

# ---------------------------------------------------------------------------
# Task role: collector (write only, no read)
# ---------------------------------------------------------------------------
resource "aws_iam_role" "collector_task" {
  name                 = "${local.name}-ecs-collector-task"
  assume_role_policy   = data.aws_iam_policy_document.ecs_tasks_trust.json
  permissions_boundary = local.boundary_arn
}

data "aws_iam_policy_document" "collector_task" {
  statement {
    sid = "WriteBusPositions"
    actions = [
      "dynamodb:BatchWriteItem", # batch_writer() sends batches of 25
      "dynamodb:PutItem",
    ]
    resources = [aws_dynamodb_table.bus_positions.arn]
  }
  # Ready for the feed-freshness metric in Phase 6, limited to one namespace.
  statement {
    sid       = "PublishBusFleetMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"] # PutMetricData has no resource-level control; the condition limits it
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["BusFleet"]
    }
  }
}

resource "aws_iam_role_policy" "collector_task" {
  name   = "write-bus-positions"
  role   = aws_iam_role.collector_task.id
  policy = data.aws_iam_policy_document.collector_task.json
}
