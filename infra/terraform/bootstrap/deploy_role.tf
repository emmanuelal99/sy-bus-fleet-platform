# ---------------------------------------------------------------------------
# Role 3: DEPLOY. Used by the deploy workflow after every merge to main.
#
# Why a separate role, and why it lives here in the bootstrap layer:
#   - It does a different job from Terraform: copy a new image to ECR and
#     roll it out. It cannot create, change or delete any infrastructure.
#   - Like the other pipeline roles, it is created by you (as dev-admin), not
#     by the pipeline. The apply role is denied from editing it below, so the
#     pipeline can never widen its own deploy rights.
#   - Only jobs running in the GitHub `production` environment can use it,
#     and that environment only allows the main branch.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${var.github_oidc_subject_prefix}:environment:production"]
    }
  }
}

resource "aws_iam_role" "deploy" {
  name                 = "${local.name}-deploy"
  assume_role_policy   = data.aws_iam_policy_document.deploy_trust.json
  max_session_duration = 3600
}

locals {
  ecr_repos    = "arn:aws:ecr:${var.region}:${local.account_id}:repository/${local.name}/*"
  ecs_services = "arn:aws:ecs:${var.region}:${local.account_id}:service/${local.name}/*"
  ecs_roles    = "arn:aws:iam::${local.account_id}:role/${local.name}-ecs-*"
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"] # no resource-level control in AWS
    resources = ["*"]
  }
  # Push and read images, only in this project's repositories.
  statement {
    sid = "PushProjectImages"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage",
      "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:DescribeImages",
    ]
    resources = [local.ecr_repos]
  }
  # Task definitions: AWS does not support limiting these to one family.
  statement {
    sid       = "TaskDefinitions"
    actions   = ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition"]
    resources = ["*"]
  }
  # Keep the Project/Env tags on each new task definition revision.
  statement {
    sid       = "TagNewTaskDefinitions"
    actions   = ["ecs:TagResource"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "ecs:CreateAction"
      values   = ["RegisterTaskDefinition"]
    }
  }
  # Roll out and watch, only for services in the bus-fleet cluster.
  statement {
    sid       = "DeployProjectServices"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = [local.ecs_services]
  }
  # A new task definition names the execution and task roles. Passing them
  # is allowed only for the project's ECS roles, and only to ECS.
  statement {
    sid       = "PassOnlyEcsRoles"
    actions   = ["iam:PassRole"]
    resources = [local.ecs_roles]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "deploy" {
  #checkov:skip=CKV_AWS_355:Only ecr:GetAuthorizationToken and the task definition actions use "*", because AWS offers no resource-level control for them.
  #checkov:skip=CKV_AWS_290:RegisterTaskDefinition cannot be limited by resource. The role cannot run tasks, and PassRole is limited to the project's ECS roles.
  name   = "deploy-ecs-only"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}

# The Terraform apply role must never be able to change or delete this role.
# (Its other rules allow it to manage roles named bus-fleet-*.)
data "aws_iam_policy_document" "protect_deploy_role" {
  statement {
    sid    = "NeverEditDeployRole"
    effect = "Deny"
    actions = [
      "iam:PutRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy",
      "iam:DeleteRolePolicy", "iam:UpdateAssumeRolePolicy", "iam:DeleteRole",
      "iam:PutRolePermissionsBoundary", "iam:UpdateRole",
    ]
    resources = [aws_iam_role.deploy.arn]
  }
}

resource "aws_iam_role_policy" "tf_apply_protect_deploy" {
  name   = "protect-deploy-role"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.protect_deploy_role.json
}

output "deploy_role_arn" {
  description = "GitHub repository variable DEPLOY_ROLE_ARN."
  value       = aws_iam_role.deploy.arn
}
