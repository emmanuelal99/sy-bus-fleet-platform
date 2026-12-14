# Alarm used by the API service for automatic rollback.
#
# The circuit breaker only catches tasks that fail to start or fail health
# checks. This alarm catches a deploy that starts fine but returns errors.
# If it fires while a deployment is in progress, ECS rolls back.
# Phase 6 adds email notifications and a dashboard.

resource "aws_cloudwatch_metric_alarm" "api_5xx" {
  alarm_name        = "${local.name}-api-5xx"
  alarm_description = "Fleet API is returning server errors. Used by ECS to roll back a bad deployment."
  namespace         = "AWS/ApplicationELB"
  metric_name       = "HTTPCode_Target_5XX_Count"
  dimensions = {
    LoadBalancer = aws_lb.api.arn_suffix
    TargetGroup  = aws_lb_target_group.api.arn_suffix
  }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  datapoints_to_alarm = 2 # two bad minutes in a row, so one stray error does not roll back
  threshold           = 10
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching" # no traffic is not an error
}

output "ecs_cluster" {
  value = aws_ecs_cluster.main.name
}

output "ecs_services" {
  value = {
    api       = aws_ecs_service.api.name
    collector = aws_ecs_service.collector.name
  }
}

output "ecs_role_arns" {
  description = "The deploy role in the bootstrap layer may pass only these roles to ECS."
  value = {
    execution      = aws_iam_role.ecs_execution.arn
    api_task       = aws_iam_role.api_task.arn
    collector_task = aws_iam_role.collector_task.arn
  }
}
