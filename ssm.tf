data "aws_caller_identity" "current" {}

locals {
  ssm_owner_tag              = coalesce(var.ssm_owner_tag, var.owner_email)
  ssm_allowed_userid_pattern = coalesce(var.ssm_allowed_userid_pattern, "*:${var.owner_email}")
}

# ------------------------------------------------------------------------------
# 1. EC2 Instance Profile for AWS SSM Session Manager
# ------------------------------------------------------------------------------
resource "aws_iam_role" "ec2_ssm" {
  name = "${var.name_prefix}-${var.aws_region}-ec2-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "ec2_ssm_core" {
  role       = aws_iam_role.ec2_ssm.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# Allow Bastion to manage the Owner-tagged TiDB nodes via SSM / EC2 Instance Connect
resource "aws_iam_role_policy" "ec2_ssm_internal_ops" {
  name = "${var.name_prefix}-ec2-ssm-internal-ops"
  role = aws_iam_role.ec2_ssm.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "SSMStartSessionOwnerScoped"
        Effect = "Allow"
        Action = [
          "ssm:StartSession",
          "ssm:SendCommand"
        ]
        Resource = [
          "arn:aws:ec2:${var.aws_region}:${data.aws_caller_identity.current.account_id}:instance/*"
        ]
        Condition = {
          StringEquals = {
            "ssm:resourceTag/Owner" = local.ssm_owner_tag
          }
        }
      },
      {
        Sid    = "SSMDocuments"
        Effect = "Allow"
        Action = [
          "ssm:StartSession",
          "ssm:SendCommand"
        ]
        Resource = [
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartSSHSession",
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartInteractiveCommand",
          "arn:aws:ssm:${var.aws_region}::document/SSM-SessionManagerRunShell",
          "arn:aws:ssm:${var.aws_region}::document/AWS-RunShellScript"
        ]
      },
      {
        Sid    = "EC2InstanceConnectOwnerScoped"
        Effect = "Allow"
        Action = [
          "ec2-instance-connect:SendSSHPublicKey"
        ]
        Resource = [
          "arn:aws:ec2:${var.aws_region}:${data.aws_caller_identity.current.account_id}:instance/*"
        ]
        Condition = {
          StringEquals = {
            "ec2:ResourceTag/Owner" = local.ssm_owner_tag
          }
        }
      },
      {
        Sid    = "SSMReadOnly"
        Effect = "Allow"
        Action = [
          "ssm:DescribeInstanceInformation",
          "ssm:GetCommandInvocation",
          "ssm:ListCommandInvocations",
          "ssm:TerminateSession",
          "ssm:ResumeSession",
          "ec2:DescribeInstances"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_instance_profile" "ec2_ssm" {
  name = "${var.name_prefix}-${var.aws_region}-ec2-ssm-profile"
  role = aws_iam_role.ec2_ssm.name
  tags = local.common_tags
}

# ------------------------------------------------------------------------------
# 2. Private-Subnet SSM Interface VPC Endpoints (required when enable_nat_gateway = false)
# ------------------------------------------------------------------------------
resource "aws_security_group" "ssm_vpc_endpoints" {
  name        = "${var.name_prefix}-ssm-vpce"
  description = "Allow HTTPS from VPC to AWS SSM Interface VPC Endpoints"
  vpc_id      = module.vpc.vpc_id

  ingress {
    description = "HTTPS from VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.aws_vpc_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(local.common_tags, {
    Name = "${var.name_prefix}-ssm-vpce"
  })
}

locals {
  ssm_vpc_endpoint_services = toset([
    "ssm",
    "ssmmessages",
    "ec2messages",
  ])
}

resource "aws_vpc_endpoint" "ssm" {
  for_each = local.ssm_vpc_endpoint_services

  vpc_id              = module.vpc.vpc_id
  service_name        = "com.amazonaws.${var.aws_region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = module.vpc.private_subnets
  security_group_ids  = [aws_security_group.ssm_vpc_endpoints.id]
  private_dns_enabled = true

  tags = merge(local.common_tags, {
    Name = "${var.name_prefix}-vpce-${each.value}"
  })
}

# ------------------------------------------------------------------------------
# 3. Dedicated Owner-Only SSM Login Role (restricted to local.ssm_allowed_userid_pattern
#    and EC2 instances tagged with Owner = local.ssm_owner_tag)
# ------------------------------------------------------------------------------
resource "aws_iam_role" "ssm_login" {
  name = "${var.name_prefix}-${var.aws_region}-ssm-login-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AllowOnlyOwnerToAssume"
        Effect = "Allow"
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        Action = "sts:AssumeRole"
        Condition = {
          StringLike = {
            "aws:userid" = local.ssm_allowed_userid_pattern
          }
        }
      }
    ]
  })

  tags = local.common_tags
}

resource "aws_iam_role_policy" "ssm_login_owner_scoped" {
  name = "${var.name_prefix}-ssm-login-owner-scoped"
  role = aws_iam_role.ssm_login.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "StartSessionOnlyOnOwnerTaggedInstances"
        Effect = "Allow"
        Action = [
          "ssm:StartSession"
        ]
        Resource = [
          "arn:aws:ec2:${var.aws_region}:${data.aws_caller_identity.current.account_id}:instance/*"
        ]
        Condition = {
          StringEquals = {
            "ssm:resourceTag/Owner" = local.ssm_owner_tag
          }
        }
      },
      {
        Sid    = "AllowSessionDocuments"
        Effect = "Allow"
        Action = [
          "ssm:StartSession"
        ]
        Resource = [
          "arn:aws:ssm:${var.aws_region}::document/SSM-SessionManagerRunShell",
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartInteractiveCommand",
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartSSHSession",
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartPortForwardingSession"
        ]
      },
      {
        Sid    = "ManageOwnSessionsAndDescribe"
        Effect = "Allow"
        Action = [
          "ssm:TerminateSession",
          "ssm:ResumeSession",
          "ssm:DescribeSessions",
          "ssm:GetConnectionStatus",
          "ssm:DescribeInstanceInformation",
          "ec2:DescribeInstances"
        ]
        Resource = "*"
      }
    ]
  })
}
