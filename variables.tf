# aws configure

# name prefix
variable "name_prefix" {
  type        = string
  default     = "dzg-test2"
  description = "Resource name prefix"
}

# aws region
variable "aws_region" {
  type        = string
  default     = "us-west-2"
  description = "AWS Region"
}

variable "aws_azs" {
  type        = list(string)
  default     = ["us-west-2a", "us-west-2b", "us-west-2c"]
  description = "AWS Availability Zones (3 AZs)"
}

variable "aws_vpc_cidr" {
  type        = string
  default     = "172.20.0.0/16"
  description = "AWS VPC CIDR"
}

variable "aws_private_subnets" {
  type        = list(string)
  default     = ["172.20.1.0/24", "172.20.2.0/24", "172.20.3.0/24"]
  description = "AWS Private Subnets"
}

variable "aws_public_subnets" {
  type        = list(string)
  default     = ["172.20.101.0/24", "172.20.102.0/24", "172.20.103.0/24"]
  description = "AWS Public Subnets"
}

variable "ami_id" {
  type        = string
  default     = "ami-08b291e5d88fcf465"
  description = "AMI ID for EC2 instances (Amazon Linux 2023 ARM64)"
}

## tidb & bastion configs

## servers spec

variable "tidb_instance_type" {
  type        = string
  default     = "m8g.4xlarge"
  description = "Instance type for colocated TiDB nodes (tiproxy + tidb + tikv + pd)"
}

variable "bastion_instance_type" {
  type        = string
  default     = "m8g.xlarge"
  description = "Instance type for bastion node (monitoring_servers + grafana + alertmanager + sysbench + tiup)"
}

## servers disk

variable "root_disk_size" {
  type    = number
  default = 150
}

variable "tidb_data_disk_size" {
  type        = number
  default     = 500
  description = "Data disk size (GiB) for each colocated TiDB node"
}

variable "tidb_data_disk_iops" {
  type        = number
  default     = 8000
  description = "Data disk IOPS for each colocated TiDB node"
}

variable "tidb_data_disk_throughput" {
  type        = number
  default     = 500
  description = "Data disk throughput (MB/s) for each colocated TiDB node"
}

## servers count

variable "tidb_count" {
  type        = number
  description = "The number of colocated tidb-node instances to be deployed across AZs"
  default     = 3
}

## tags

variable "owner_email" {
  type        = string
  description = "Owner email used for the Owner tag and AWS SSM access control (set in terraform.tfvars)"
}

variable "tags" {
  type = map(string)
  default = {
    "Project"      = "Super Studio"
    "Environment"  = "test"
    "auto-cleanup" = "exclude"
  }
  description = "The tags to be added to the resources (Owner is merged automatically from var.owner_email)"
}

## private VM SSH public key file (user-managed, e.g. RSA-4096 with passphrase on local PC)
variable "private_vm_public_key_path" {
  type        = string
  description = "Local path to the SSH public key file injected into private TiDB VMs (set in terraform.tfvars)"
}

variable "enable_ssh_agent_check" {
  type        = bool
  default     = true
  description = "Verify local ssh-agent has var.private_vm_public_key_path loaded before terraform apply (required for ssh -A and TiUP --ssh=system)"
}

## internal tidb lb allow from
variable "tidb_lb_allow_from" {
  type    = list(string)
  default = ["172.20.0.0/16"]
}

## AWS SSM Session Manager access control
variable "ssm_owner_tag" {
  type        = string
  default     = null
  description = "Optional override for EC2 Owner tag value required by ssm:resourceTag/Owner (defaults to var.owner_email)"
}

variable "ssm_allowed_userid_pattern" {
  type        = string
  default     = null
  description = "Optional override for aws:userid pattern allowed to assume the SSM login role (defaults to '*:<var.owner_email>')"
}
