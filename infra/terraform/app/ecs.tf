# ECS cluster, task definitions and services.

resource "aws_ecs_cluster" "main" {
  name = local.name

  # Container Insights: CPU, memory and task counts per service in CloudWatch.
  # Needed to see autoscaling happen during the load test.
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

# One log group per service, so each service's logs are easy to find.
resource "aws_cloudwatch_log_group" "service" {
  #checkov:skip=CKV_AWS_158:Logs are encrypted with the CloudWatch default key; a customer managed key is a future improvement.
  #checkov:skip=CKV_AWS_338:30 days is enough for a portfolio project and keeps cost low.
  for_each          = toset(["collector", "api"])
  name              = "/${local.name}/${each.key}"
  retention_in_days = var.log_retention_days
}

locals {
  # Settings both containers share.
  container_common = {
    essential              = true
    readonlyRootFilesystem = true    # nothing in the image can be changed at runtime
    user                   = "10001" # the non-root user from the Dockerfile
    # The filesystem is read-only, so give the app a small writable /tmp.
    mountPoints = [{ sourceVolume = "tmp", containerPath = "/tmp", readOnly = false }]
  }

  log_options = {
    for svc in ["collector", "api"] : svc => {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.service[svc].name
        awslogs-region        = var.region
        awslogs-stream-prefix = svc
      }
    }
  }
}

# ---------------------------------------------------------------------------
# Fleet API
# ---------------------------------------------------------------------------
resource "aws_ecs_task_definition" "api" {
  family                   = "${local.name}-api"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc" # each task gets its own network card and security group
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.api_task.arn

  # Graviton (ARM): about 20% cheaper, and CI already builds arm64 images.
  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  volume {
    name = "tmp" # Fargate ephemeral storage, deleted when the task stops
  }

  container_definitions = jsonencode([
    merge(local.container_common, {
      name         = "api"
      image        = "${aws_ecr_repository.service["api"].repository_url}:${var.seed_image_tag}"
      portMappings = [{ containerPort = 8080, protocol = "tcp" }]
      environment = [
        { name = "TABLE_NAME", value = aws_dynamodb_table.bus_positions.name },
        { name = "AWS_REGION", value = var.region },
        { name = "APP_VERSION", value = var.seed_image_tag }, # the deploy pipeline sets this to the commit SHA
      ]
      logConfiguration = local.log_options["api"]
    })
  ])
}

resource "aws_ecs_service" "api" {
  #checkov:skip=CKV_AWS_333:No NAT gateway (saves about $35/month), so tasks need a public IP to reach ECR and BODS. The security group allows no inbound traffic except from the load balancer.
  name             = "${local.name}-api"
  cluster          = aws_ecs_cluster.main.id
  task_definition  = aws_ecs_task_definition.api.arn
  desired_count    = var.api_min_tasks
  launch_type      = "FARGATE"
  platform_version = "LATEST"

  network_configuration {
    subnets          = aws_subnet.public[*].id # spread across both Availability Zones
    security_groups  = [aws_security_group.api.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.api.arn
    container_name   = "api"
    container_port   = 8080
  }

  # Give a new task time to start before load balancer health checks count.
  health_check_grace_period_seconds = 60

  # Rolling deploy: start new tasks first (up to 200%), and only stop old
  # ones once the new ones are healthy (never below 100%).
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  # Automatic rollback #1: new tasks keep failing to start or failing
  # health checks -> ECS stops the deployment and goes back to the last
  # working task definition.
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # Automatic rollback #2: tasks start and pass health checks, but the
  # app returns errors -> the 5xx alarm fires during the deployment and
  # ECS rolls back.
  alarms {
    alarm_names = [aws_cloudwatch_metric_alarm.api_5xx.alarm_name]
    enable      = true
    rollback    = true
  }

  propagate_tags          = "SERVICE" # tasks get the Project/Env tags, for cost reports
  enable_ecs_managed_tags = true

  # The deploy pipeline changes the task definition; autoscaling changes
  # the task count. Terraform must not undo either of them.
  lifecycle {
    ignore_changes = [task_definition, desired_count]
  }

  depends_on = [aws_lb_listener.http]
}

# ---------------------------------------------------------------------------
# Collector
# ---------------------------------------------------------------------------
resource "aws_ecs_task_definition" "collector" {
  family                   = "${local.name}-collector"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.task_cpu
  memory                   = var.task_memory
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.collector_task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  volume {
    name = "tmp"
  }

  container_definitions = jsonencode([
    merge(local.container_common, {
      name  = "collector"
      image = "${aws_ecr_repository.service["collector"].repository_url}:${var.seed_image_tag}"
      environment = [
        { name = "TABLE_NAME", value = aws_dynamodb_table.bus_positions.name },
        { name = "AWS_REGION", value = var.region },
        { name = "POLL_SECONDS", value = tostring(var.poll_seconds) },
      ]
      # ECS reads the secret with the EXECUTION role and passes it in as an
      # environment variable. The value is never in Terraform, the image or Git.
      secrets = [
        { name = "BODS_API_KEY", valueFrom = aws_secretsmanager_secret.bods_api_key.arn },
      ]
      logConfiguration = local.log_options["collector"]
    })
  ])
}

resource "aws_ecs_service" "collector" {
  #checkov:skip=CKV_AWS_333:No NAT gateway (saves about $35/month), so the task needs a public IP to reach BODS and ECR. Its security group allows no inbound traffic at all.
  name             = "${local.name}-collector"
  cluster          = aws_ecs_cluster.main.id
  task_definition  = aws_ecs_task_definition.collector.arn
  desired_count    = 1 # exactly one poller; more would just call BODS more often
  launch_type      = "FARGATE"
  platform_version = "LATEST"

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.collector.id]
    assign_public_ip = true
  }

  # Two pollers run for a moment during a deploy. That is safe: writes use
  # the vehicle ID as the key, so the same bus is simply overwritten.
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  propagate_tags          = "SERVICE"
  enable_ecs_managed_tags = true

  lifecycle {
    ignore_changes = [task_definition]
  }
}
