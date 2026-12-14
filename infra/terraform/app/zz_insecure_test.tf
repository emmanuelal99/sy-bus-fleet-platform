# DELIBERATELY INSECURE - for testing the Checkov gate only. Never merge.
resource "aws_security_group" "insecure_test" {
  name        = "bus-fleet-insecure-test"
  description = "Checkov should block this"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH from anywhere"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
