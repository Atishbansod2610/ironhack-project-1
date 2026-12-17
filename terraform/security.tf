# The firewall: one security group per machine (web-server, worker-server, data-server).
# Security group for the public web server
resource "aws_security_group" "web" {
  name        = "votingapp-web-${local.student}"
  description = "Allow web traffic and SSH from my IP"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP for Vote"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTP for Result"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH from my IP only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "web-server"
  }
}
# Security group for the private worker server
resource "aws_security_group" "worker" {
  name        = "votingapp-worker-${local.student}"
  description = "Allow SSH only from the web server"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "SSH from web server jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "worker-server"
  }
}
# Security group for the private data server
resource "aws_security_group" "data" {
  name        = "votingapp-data-${local.student}"
  description = "Allow Redis and PostgreSQL from application servers"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "Redis from web and worker servers"
    from_port   = 6379
    to_port     = 6379
    protocol    = "tcp"
    security_groups = [
      aws_security_group.web.id,
      aws_security_group.worker.id
    ]
  }

  ingress {
    description = "PostgreSQL from web and worker servers"
    from_port   = 5432
    to_port     = 5432
    protocol    = "tcp"
    security_groups = [
      aws_security_group.web.id,
      aws_security_group.worker.id
    ]
  }

  ingress {
    description     = "SSH from web server jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "data-server"
  }
}
