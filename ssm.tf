data "aws_caller_identity" "current" {}

locals {
  ssm_owner_tag              = coalesce(var.ssm_owner_tag, var.owner_email)
  ssm_allowed_userid_pattern = coalesce(var.ssm_allowed_userid_pattern, "*:${var.owner_email}")
}

# ------------------------------------------------------------------------------
# 1. EC2 Instance Profile for Bastion AWS SSM Session Manager (no SSM on private TiDB VMs)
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

resource "aws_iam_instance_profile" "ec2_ssm" {
  name = "${var.name_prefix}-${var.aws_region}-ec2-ssm-profile"
  role = aws_iam_role.ec2_ssm.name
  tags = local.common_tags
}

# ------------------------------------------------------------------------------
# 2. Dedicated Owner-Only SSM Login Role (restricted to var.owner_email and
#    EC2 instances tagged with Owner = var.owner_email)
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
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartPortForwardingSession",
          "arn:aws:ssm:${var.aws_region}::document/AWS-StartPortForwardingSessionToRemoteHost"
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
