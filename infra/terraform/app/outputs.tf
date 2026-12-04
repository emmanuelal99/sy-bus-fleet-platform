output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  value = aws_subnet.private[*].id
}

output "ecr_repository_urls" {
  value = { for k, r in aws_ecr_repository.service : k => r.repository_url }
}

output "dynamodb_table" {
  value = aws_dynamodb_table.bus_positions.name
}

output "bods_secret_arn" {
  value = aws_secretsmanager_secret.bods_api_key.arn
}

output "security_group_ids" {
  value = {
    alb       = aws_security_group.alb.id
    api       = aws_security_group.api.id
    collector = aws_security_group.collector.id
  }
}
