# Autoscaling for the Fleet API (the collector always runs exactly one task).
#
# Target tracking works like a thermostat: you choose a target, and AWS adds
# or removes tasks to stay near it. Two policies run side by side. AWS scales
# OUT when either one asks, and scales IN only when both agree.

resource "aws_appautoscaling_target" "api" {
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.api.name}"
  min_capacity       = var.api_min_tasks
  max_capacity       = var.api_max_tasks # the cost cap
}

# Policy 1: keep average CPU near the target.
resource "aws_appautoscaling_policy" "api_cpu" {
  name               = "${local.name}-api-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.api.service_namespace
  scalable_dimension = aws_appautoscaling_target.api.scalable_dimension
  resource_id        = aws_appautoscaling_target.api.resource_id

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = var.api_cpu_target
    scale_out_cooldown = 60  # add tasks quickly when load arrives
    scale_in_cooldown  = 180 # remove them slowly, to avoid flapping up and down
  }
}

# Policy 2: keep requests per task near the target.
# Why both: CPU reacts to heavy requests; request count reacts to a flood of
# light ones (like k6), sometimes before CPU rises.
resource "aws_appautoscaling_policy" "api_requests" {
  name               = "${local.name}-api-requests"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.api.service_namespace
  scalable_dimension = aws_appautoscaling_target.api.scalable_dimension
  resource_id        = aws_appautoscaling_target.api.resource_id

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${aws_lb.api.arn_suffix}/${aws_lb_target_group.api.arn_suffix}"
    }
    target_value       = var.api_requests_per_task_target
    scale_out_cooldown = 60
    scale_in_cooldown  = 180
  }
}
