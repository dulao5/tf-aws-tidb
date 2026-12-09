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
  default     = "ami-0dfb37a96b613c174"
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

variable "tags" {
  type = map(string)
  default = {
    "Owner"        = "zhigang.du@pingcap.com"
    "Project"      = "Super Studio"
    "Environment"  = "test"
    "auto-cleanup" = "exclude"
  }
  description = "The tags to be added to the resources"
}

## bastion allow ssh from
variable "bastion_allow_ssh_from" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}

## internal tidb lb allow from
variable "tidb_lb_allow_from" {
  type    = list(string)
  default = ["172.20.0.0/16"]
}
