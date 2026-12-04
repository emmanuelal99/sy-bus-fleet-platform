# Lets GitHub Actions log in to AWS with short-lived tokens: no stored keys.

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_oidc_provider ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  # AWS now verifies GitHub's certificate itself; this value is kept for older tooling.
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

data "aws_iam_openid_connect_provider" "github" {
  count = var.create_oidc_provider ? 0 : 1
  url   = "https://token.actions.githubusercontent.com"
}

locals {
  oidc_provider_arn = var.create_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : data.aws_iam_openid_connect_provider.github[0].arn
  oidc_host         = "token.actions.githubusercontent.com"
  state_bucket_arn  = aws_s3_bucket.tfstate.arn
}

# ---------------------------------------------------------------------------
# Role 1: terraform PLAN (read-only). Used by pull requests.
# Why: anyone opening a pull request triggers a plan, so this role can look
# but never change anything.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "plan_trust" {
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
      values   = ["${var.github_oidc_subject_prefix}:pull_request"] # only pull requests in this repo
    }
  }
}

resource "aws_iam_role" "tf_plan" {
  name                 = "${local.name}-tf-plan"
  assume_role_policy   = data.aws_iam_policy_document.plan_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "tf_plan_readonly" {
  role       = aws_iam_role.tf_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# Plan needs to read state and create/remove the lock file, nothing more.
data "aws_iam_policy_document" "plan_state" {
  statement {
    sid       = "ReadState"
    actions   = ["s3:ListBucket"]
    resources = [local.state_bucket_arn]
  }
  statement {
    sid       = "ReadStateObjects"
    actions   = ["s3:GetObject"]
    resources = ["${local.state_bucket_arn}/*"]
  }
  statement {
    sid       = "LockFileOnly"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_bucket_arn}/*.tflock"]
  }
}

resource "aws_iam_role_policy" "tf_plan_state" {
  name   = "state-access"
  role   = aws_iam_role.tf_plan.id
  policy = data.aws_iam_policy_document.plan_state.json
}

# ---------------------------------------------------------------------------
# Permissions boundary: the MOST any bus fleet workload role can ever do.
# The apply role can only create or change roles that carry this boundary,
# so the pipeline can never create a role more powerful than this, even by
# mistake or if the pipeline were compromised.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "workload_boundary" {
  #checkov:skip=CKV_AWS_356:Only ecr:GetAuthorizationToken, cloudwatch:PutMetricData and kms:Decrypt use "*", because AWS doesn't support narrower resources for them; the last two are limited by conditions.
  #checkov:skip=CKV_AWS_111:Write access is limited to this project's table, log groups and metric namespace.
  statement {
    sid = "ProjectTableOnly"
    actions = [
      "dynamodb:DescribeTable", "dynamodb:GetItem", "dynamodb:BatchGetItem",
      "dynamodb:Query", "dynamodb:Scan", "dynamodb:PutItem",
      "dynamodb:UpdateItem", "dynamodb:DeleteItem", "dynamodb:BatchWriteItem",
      "dynamodb:ConditionCheckItem",
    ]
    resources = [
      "arn:aws:dynamodb:${var.region}:${local.account_id}:table/bus_positions",
      "arn:aws:dynamodb:${var.region}:${local.account_id}:table/bus_positions/*",
    ]
  }
  statement {
    sid = "ProjectLogsOnly"
    actions = [
      "logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents",
      "logs:DescribeLogStreams",
    ]
    resources = [
      "arn:aws:logs:${var.region}:${local.account_id}:log-group:/${local.name}/*",
      "arn:aws:logs:${var.region}:${local.account_id}:log-group:/${local.name}/*:*",
    ]
  }
  statement {
    sid       = "ProjectImagesOnly"
    actions   = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"]
    resources = ["arn:aws:ecr:${var.region}:${local.account_id}:repository/${local.name}/*"]
  }
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"] # AWS only supports "*" for this action
    resources = ["*"]
  }
  statement {
    sid       = "ProjectMetricsOnly"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = ["BusFleet"]
    }
  }
  statement {
    sid       = "ProjectSecretsOnly"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${local.account_id}:secret:${local.name}/*"]
  }
  statement {
    sid       = "DecryptViaServicesOnly"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:ViaService"
      values = [
        "secretsmanager.${var.region}.amazonaws.com",
        "dynamodb.${var.region}.amazonaws.com",
        "ecr.${var.region}.amazonaws.com",
        "logs.${var.region}.amazonaws.com",
      ]
    }
  }
}

resource "aws_iam_policy" "workload_boundary" {
  name        = "${local.name}-workload-boundary"
  description = "Maximum permissions for any bus fleet workload role"
  policy      = data.aws_iam_policy_document.workload_boundary.json
}

# ---------------------------------------------------------------------------
# Role 2: terraform APPLY (makes changes). Only from the `infra` environment,
# which needs your approval in GitHub before each run.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "apply_trust" {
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
      values   = ["${var.github_oidc_subject_prefix}:environment:infra"]
    }
  }
}

resource "aws_iam_role" "tf_apply" {
  name                 = "${local.name}-tf-apply"
  assume_role_policy   = data.aws_iam_policy_document.apply_trust.json
  max_session_duration = 3600
}

# Broad rights for AWS services, but NOT for IAM (handled below).
resource "aws_iam_role_policy_attachment" "tf_apply_poweruser" {
  role       = aws_iam_role.tf_apply.name
  policy_arn = "arn:aws:iam::aws:policy/PowerUserAccess"
}

# IAM rights only for roles and policies whose names start with "bus-fleet-",
# and only for roles that carry the workload boundary.
# Why: the pipeline can create the roles this project needs (ECS task roles,
# the flow logs role) but cannot touch any other role in the account, and
# cannot create a role more powerful than the boundary.
locals {
  project_roles    = "arn:aws:iam::${local.account_id}:role/${local.name}-*"
  project_policies = "arn:aws:iam::${local.account_id}:policy/${local.name}-*"
  boundary_arn     = aws_iam_policy.workload_boundary.arn
}

data "aws_iam_policy_document" "apply_iam" {
  # Creating a role, or changing what it can do, only works if the role
  # has the boundary attached.
  statement {
    sid = "ChangeProjectRolesOnlyWithBoundary"
    actions = [
      "iam:CreateRole", "iam:PutRolePermissionsBoundary",
      "iam:PutRolePolicy", "iam:DeleteRolePolicy",
      "iam:AttachRolePolicy", "iam:DetachRolePolicy",
    ]
    resources = [local.project_roles]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [local.boundary_arn]
    }
  }
  # Everything else on project roles (read, tag, delete, pass to a service).
  statement {
    sid = "ManageProjectRoles"
    actions = [
      "iam:GetRole", "iam:DeleteRole", "iam:UpdateRole",
      "iam:TagRole", "iam:UntagRole", "iam:ListRoleTags",
      "iam:UpdateAssumeRolePolicy", "iam:PassRole",
      "iam:GetRolePolicy", "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies", "iam:ListInstanceProfilesForRole",
    ]
    resources = [local.project_roles]
  }
  statement {
    sid = "ManageProjectPolicies"
    actions = [
      "iam:CreatePolicy", "iam:DeletePolicy", "iam:GetPolicy",
      "iam:CreatePolicyVersion", "iam:DeletePolicyVersion",
      "iam:GetPolicyVersion", "iam:ListPolicyVersions",
      "iam:TagPolicy", "iam:UntagPolicy",
    ]
    resources = [local.project_policies]
  }
  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/aws-service-role/*"]
  }
  # Never remove the boundary from a role.
  statement {
    sid       = "NeverRemoveBoundary"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary"]
    resources = ["*"]
  }
  # Never change the boundary policy itself.
  statement {
    sid    = "NeverEditBoundaryPolicy"
    effect = "Deny"
    actions = [
      "iam:CreatePolicyVersion", "iam:DeletePolicyVersion",
      "iam:SetDefaultPolicyVersion", "iam:DeletePolicy",
    ]
    resources = [local.boundary_arn]
  }
  # Never change the pipeline's own roles.
  statement {
    sid    = "NeverEditPipelineRoles"
    effect = "Deny"
    actions = [
      "iam:PutRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy",
      "iam:DeleteRolePolicy", "iam:UpdateAssumeRolePolicy", "iam:DeleteRole",
      "iam:PutRolePermissionsBoundary",
    ]
    resources = [aws_iam_role.tf_apply.arn, aws_iam_role.tf_plan.arn]
  }
}

resource "aws_iam_role_policy" "tf_apply_iam" {
  name   = "project-iam-only"
  role   = aws_iam_role.tf_apply.id
  policy = data.aws_iam_policy_document.apply_iam.json
}
