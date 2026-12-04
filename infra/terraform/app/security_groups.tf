# Security groups are firewalls around each part of the system.
# Rule of thumb: allow only the traffic each part actually needs.

# AWS's list of CloudFront addresses that connect to origins.
# Why: the load balancer will only accept traffic from CloudFront (Phase 5),
# so nobody can skip the WAF by calling the load balancer directly.
data "aws_ec2_managed_prefix_list" "cloudfront" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "alb" {
  #checkov:skip=CKV2_AWS_5:Attached to the load balancer and ECS services in Phase 4. Remove this skip then.
  name        = "${local.name}-alb"
  description = "Load balancer: HTTP from CloudFront only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-alb" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_cloudfront" {
  #checkov:skip=CKV_AWS_260:Port 80 is only open to CloudFront's address list, not the internet; CloudFront handles HTTPS for visitors.
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from CloudFront edge locations only"
  prefix_list_id    = data.aws_ec2_managed_prefix_list.cloudfront.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_egress_rule" "alb_to_api" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward requests to the Fleet API tasks"
  referenced_security_group_id = aws_security_group.api.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_security_group" "api" {
  #checkov:skip=CKV2_AWS_5:Attached to the load balancer and ECS services in Phase 4. Remove this skip then.
  name        = "${local.name}-api"
  description = "Fleet API tasks: traffic from the load balancer only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-api" }
}

resource "aws_vpc_security_group_ingress_rule" "api_from_alb" {
  security_group_id            = aws_security_group.api.id
  description                  = "Requests from the load balancer"
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "api_https_out" {
  security_group_id = aws_security_group.api.id
  description       = "HTTPS to AWS services (ECR, DynamoDB, CloudWatch)"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_security_group" "collector" {
  #checkov:skip=CKV2_AWS_5:Attached to the load balancer and ECS services in Phase 4. Remove this skip then.
  name        = "${local.name}-collector"
  description = "Collector tasks: no inbound traffic at all"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.name}-collector" }
}

resource "aws_vpc_security_group_egress_rule" "collector_https_out" {
  security_group_id = aws_security_group.collector.id
  description       = "HTTPS to BODS and AWS services"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
