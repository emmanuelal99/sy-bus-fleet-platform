# Application Load Balancer in front of the Fleet API.
#
# It spreads requests across the API tasks, removes unhealthy ones, and is
# what autoscaling and the rollback alarm measure. In Phase 5 CloudFront and
# WAF go in front of it, and its security group only accepts CloudFront.

resource "aws_lb" "api" {
  #checkov:skip=CKV_AWS_150:The app layer is destroyed between work sessions to save money, so deletion protection would get in the way.
  #checkov:skip=CKV_AWS_91:Access logs are a future improvement; CloudFront logs every request from Phase 5.
  #checkov:skip=CKV2_AWS_20:No HTTP to HTTPS redirect needed: visitors never reach the load balancer directly, and CloudFront redirects to HTTPS in Phase 5.
  #checkov:skip=CKV2_AWS_28:WAF is attached to CloudFront in Phase 5, and the security group only accepts CloudFront, so no request can skip it.
  name               = "${local.name}-alb"
  load_balancer_type = "application"
  internal           = false
  subnets            = aws_subnet.public[*].id
  security_groups    = [aws_security_group.alb.id]

  # Drop requests with malformed headers (a request smuggling defence).
  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "api" {
  #checkov:skip=CKV_AWS_378:Traffic from the load balancer to the tasks stays inside the VPC; HTTPS for visitors ends at CloudFront in Phase 5.
  name        = "${local.name}-api"
  port        = 8080
  protocol    = "HTTP"
  target_type = "ip" # Fargate tasks are registered by their own IP address
  vpc_id      = aws_vpc.main.id

  # Wait 30 seconds for in-flight requests before removing a task (default 300),
  # so deploys and scale-in finish quickly.
  deregistration_delay = 30

  # /health returns 200 only when the API can reach DynamoDB, so a task that
  # cannot do its job is taken out of service.
  health_check {
    path                = "/health"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "http" {
  #checkov:skip=CKV_AWS_2:HTTPS for visitors ends at CloudFront (Phase 5); only CloudFront can reach this listener.
  #checkov:skip=CKV_AWS_103:No TLS on this listener for the same reason; TLS 1.2+ is enforced at CloudFront.
  load_balancer_arn = aws_lb.api.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}

output "alb_dns_name" {
  description = "Load balancer address. Only reachable from CloudFront, or your IP while testing."
  value       = aws_lb.api.dns_name
}
