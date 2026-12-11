locals {
  common_tags = merge(var.tags, {
    "Owner" = var.owner_email
  })

  ec2_tags = merge(local.common_tags, {
    "auto-cleanup" = "exclude"
  })

  tidb_nodes = [
    for i, instance in module.ec2_internal_tidb : {
      ip = instance.private_ip
      az = var.aws_azs[i % length(var.aws_azs)]
    }
  ]
}

# vpc settings

# using terraform aws vpc module
# https://registry.terraform.io/modules/terraform-aws-modules/vpc/aws/latest
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "5.0.0"

  name = "${var.name_prefix}-vpc-${var.aws_region}"

  cidr = var.aws_vpc_cidr

  azs             = var.aws_azs
  private_subnets = var.aws_private_subnets
  public_subnets  = var.aws_public_subnets

  # Single shared NAT Gateway for all private subnets (Bastion + 3 TiDB nodes, no public IPs).
  enable_nat_gateway = true
  single_nat_gateway = true

  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = local.common_tags
}

module "security_group_bastion" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 4.0"

  name        = "${var.name_prefix}-bastion"
  description = "bastion(tiup + monitoring + sysbench) security group (SSM only, no inbound SSH)"
  vpc_id      = module.vpc.vpc_id

  egress_rules = ["all-all"]

  tags = local.common_tags
}

module "security_group_internal_tidb" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 4.0"

  name        = "${var.name_prefix}-internal-tidb"
  description = "tidb internal security group"
  vpc_id      = module.vpc.vpc_id

  # allow tidb & monitoring internal traffic within self security group
  ingress_with_self = [
    {
      rule = "all-all"
    },
  ]

  # allow bastion ssh and tiup ports
  ingress_with_source_security_group_id = [
    {
      rule                     = "all-all"
      description              = "allow all from bastion"
      source_security_group_id = module.security_group_bastion.security_group_id
    }
  ]

  egress_rules = ["all-all"]

  tags = local.common_tags
}

module "security_group_internal_tidb_load_balancer" {
  source  = "terraform-aws-modules/security-group/aws"
  version = "~> 4.0"

  name        = "${var.name_prefix}-internal-tidb-load-balancer"
  description = "tidb internal load balancer security group"
  vpc_id      = module.vpc.vpc_id

  ingress_with_cidr_blocks = [
    {
      from_port   = 6000
      to_port     = 6000
      description = "tiproxy sql port"
      protocol    = "tcp"
      cidr_blocks = join(",", var.tidb_lb_allow_from)
    },
    {
      from_port   = 3080
      to_port     = 3080
      description = "tiproxy health check port"
      protocol    = "tcp"
      cidr_blocks = join(",", var.tidb_lb_allow_from)
    },
    {
      from_port   = 4000
      to_port     = 4000
      description = "tidb sql port"
      protocol    = "tcp"
      cidr_blocks = join(",", var.tidb_lb_allow_from)
    },
    {
      from_port   = 3000
      to_port     = 3000
      description = "grafana port"
      protocol    = "tcp"
      cidr_blocks = join(",", var.tidb_lb_allow_from)
    },
    {
      from_port   = 2379
      to_port     = 2379
      description = "tidb dashboard port"
      protocol    = "tcp"
      cidr_blocks = join(",", var.tidb_lb_allow_from)
    }
  ]

  egress_rules = ["all-all"]

  tags = local.common_tags
}

# key pair settings (only user-supplied public key for private TiDB VMs; no private key in tfstate)

module "key_pair_tidb_internal" {
  source = "terraform-aws-modules/key-pair/aws"

  key_name           = "${var.name_prefix}-${var.aws_region}-internal"
  create_private_key = false
  public_key         = trimspace(file(var.private_vm_public_key_path))
}

# EC2 Module

# bastion ec2 instance (private subnet, no public IP, SSM only, zero SSH keys stored on disk)
module "ec2_bastion" {
  source = "terraform-aws-modules/ec2-instance/aws"

  name = "${var.name_prefix}-bastion"

  ami               = var.ami_id
  instance_type     = var.bastion_instance_type
  availability_zone = var.aws_azs[0]
  subnet_id         = element(module.vpc.private_subnets, 0)
  vpc_security_group_ids = [
    module.security_group_bastion.security_group_id,
    module.security_group_internal_tidb.security_group_id,
    module.security_group_internal_tidb_load_balancer.security_group_id,
  ]
  associate_public_ip_address = false
  iam_instance_profile        = aws_iam_instance_profile.ec2_ssm.name

  tags = local.ec2_tags

  enable_volume_tags = false
  root_block_device = [
    {
      volume_type = "gp3"
      volume_size = var.root_disk_size
      throughput  = 200
    }
  ]

  # user data: no SSH keys stored on bastion; install mysql client, sysbench, and tiup
  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    mkdir -p /data /tidb-deploy
    chown -R ec2-user:ec2-user /data /tidb-deploy

    dnf install -y mariadb105 mariadb105-devel git gcc gcc-c++ make automake autoconf libtool pkgconf-pkg-config openssl-devel
    if ! command -v sysbench >/dev/null 2>&1; then
      rm -rf /tmp/sysbench
      git clone --depth 1 https://github.com/akopytov/sysbench.git /tmp/sysbench
      cd /tmp/sysbench
      ./autogen.sh
      ./configure --with-mysql
      make -j"$(nproc)"
      make install
      rm -rf /tmp/sysbench
    fi

    su - ec2-user -c "curl --proto '=https' --tlsv1.2 -sSf https://tiup-mirrors.pingcap.com/install.sh | sh" || true

    # Security cleanup: remove unused python3-lxml (CVE-2026-41066), any root/ec2-user static SSH keys, and cloud-init cached user-data
    dnf remove -y python3-lxml || true
    rm -rf /root/.ssh/authorized_keys /root/.ssh/id_* /home/ec2-user/.ssh/authorized_keys /home/ec2-user/.ssh/id_*
    rm -rf /var/lib/cloud/instances/*/user-data* /var/lib/cloud/instances/*/scripts/* /var/lib/cloud/instance/user-data* /var/lib/cloud/instance/scripts/*
  EOF
}

# colocated tidb-node ec2 instances across 3 AZs (tiproxy + tidb + tikv + pd; no SSM, user pubkey SSH only)
module "ec2_internal_tidb" {
  source = "terraform-aws-modules/ec2-instance/aws"

  count = var.tidb_count

  name = "${var.name_prefix}-tidb-node-${count.index}"

  ami           = var.ami_id
  instance_type = var.tidb_instance_type
  subnet_id     = element(module.vpc.private_subnets, count.index % length(module.vpc.private_subnets))
  vpc_security_group_ids = [
    module.security_group_internal_tidb.security_group_id,
    module.security_group_internal_tidb_load_balancer.security_group_id,
  ]
  associate_public_ip_address = false
  key_name                    = module.key_pair_tidb_internal.key_pair_name

  tags = local.ec2_tags

  enable_volume_tags = false
  root_block_device = [
    {
      volume_type = "gp3"
      volume_size = var.root_disk_size
      throughput  = 200
    }
  ]
  ebs_block_device = [
    {
      device_name = "/dev/sdf"
      volume_type = "gp3"
      volume_size = var.tidb_data_disk_size
      iops        = var.tidb_data_disk_iops
      throughput  = var.tidb_data_disk_throughput
    }
  ]

  # user data: format & mount data disk to /data
  user_data = <<-EOF
    #!/bin/bash
    set -euxo pipefail

    DATA_DEV="/dev/sdf"
    if [ ! -b "$DATA_DEV" ]; then
      for dev in /dev/nvme1n1 /dev/xvdf; do
        if [ -b "$dev" ]; then
          DATA_DEV="$dev"
          break
        fi
      done
    fi

    if ! blkid "$DATA_DEV"; then
      mkfs -t ext4 -E nodiscard "$DATA_DEV"
    fi

    mkdir -p /data /tidb-deploy
    DEV_UUID=$(blkid -s UUID -o value "$DATA_DEV")
    if ! grep -q "$DEV_UUID" /etc/fstab; then
      echo "UUID=$DEV_UUID /data ext4 defaults,nofail,noatime,nodelalloc 0 2" >> /etc/fstab
    fi
    mount -a
    chown -R ec2-user:ec2-user /data /tidb-deploy

    # Security cleanup: remove unused python3-lxml (CVE-2026-41066), default AWS /root/.ssh/authorized_keys, and cloud-init cached user-data
    dnf remove -y python3-lxml || true
    rm -rf /root/.ssh/authorized_keys /root/.ssh/id_*
    rm -rf /var/lib/cloud/instances/*/user-data* /var/lib/cloud/instances/*/scripts/* /var/lib/cloud/instance/user-data* /var/lib/cloud/instance/scripts/*
  EOF
}

# Load Balancer (NLB)
# - 4000 -> tidb-node TiProxy (6000, health check HTTP 3080 /api/debug/health)
# - 3000 -> bastion Grafana (3000)
# - 2379 -> tidb-node TiDB Dashboard / PD (2379)
module "nlb_internal_tidb" {
  source                           = "terraform-aws-modules/alb/aws"
  version                          = "8.7.0"
  name                             = "${var.name_prefix}-internal-nlb-tidb"
  load_balancer_type               = "network"
  vpc_id                           = module.vpc.vpc_id
  subnets                          = module.vpc.private_subnets
  internal                         = true
  enable_cross_zone_load_balancing = true

  tags = local.common_tags

  target_groups = [
    {
      name_prefix        = "tiprx-"
      backend_protocol   = "TCP"
      backend_port       = 6000
      target_type        = "instance"
      preserve_client_ip = false
      targets = {
        for i, instance in module.ec2_internal_tidb :
        "target-${i}" => {
          target_id = instance.id
          port      = 6000
        }
      }
      health_check = {
        enabled             = true
        protocol            = "HTTP"
        port                = "3080"
        matcher             = "200"
        interval            = 10
        path                = "/api/debug/health"
        healthy_threshold   = 3
        unhealthy_threshold = 3
        timeout             = 6
      }
    },
    {
      name_prefix        = "gra-"
      backend_protocol   = "TCP"
      backend_port       = 3000
      target_type        = "instance"
      preserve_client_ip = false
      targets = {
        "target-0" = {
          target_id = module.ec2_bastion.id
          port      = 3000
        }
      }
    },
    {
      name_prefix        = "dash-"
      backend_protocol   = "TCP"
      backend_port       = 2379
      target_type        = "instance"
      preserve_client_ip = false
      targets = {
        for i, instance in module.ec2_internal_tidb :
        "target-${i}" => {
          target_id = instance.id
          port      = 2379
        }
      }
      health_check = {
        enabled             = true
        protocol            = "HTTP"
        matcher             = "200"
        interval            = 10
        path                = "/dashboard/"
        healthy_threshold   = 3
        unhealthy_threshold = 3
        timeout             = 6
      }
    },
  ]

  http_tcp_listeners = [
    {
      port               = 4000
      protocol           = "TCP"
      target_group_index = 0
    },
    {
      port               = 3000
      protocol           = "TCP"
      target_group_index = 1
    },
    {
      port               = 2379
      protocol           = "TCP"
      target_group_index = 2
    },
  ]

  depends_on = [
    module.ec2_bastion,
    module.ec2_internal_tidb,
  ]
}

## make tidb cluster config from template
resource "local_file" "tidb_cluster_config" {
  content = templatefile("${path.module}/files/tiup-topology.yaml.tpl", {
    tidb_nodes         = local.tidb_nodes
    monitor_private_ip = module.ec2_bastion.private_ip
  })
  filename        = "${path.module}/tiup-topology.yaml"
  file_permission = "0644"
}

resource "local_file" "connect_script" {
  content = templatefile("${path.module}/files/connect.sh.tpl", {
    aws_region                 = var.aws_region
    bastion_instance_id        = module.ec2_bastion.id
    nlb_internal_tidb          = module.nlb_internal_tidb.lb_dns_name
    ssm_login_role_arn         = aws_iam_role.ssm_login.arn
    private_vm_public_key_path = var.private_vm_public_key_path
  })
  filename        = "${path.module}/connect.sh"
  file_permission = "0755"
}

resource "local_file" "connect_grafana_script" {
  content = templatefile("${path.module}/files/connect-grafana.sh.tpl", {
    aws_region          = var.aws_region
    bastion_instance_id = module.ec2_bastion.id
    ssm_login_role_arn  = aws_iam_role.ssm_login.arn
  })
  filename        = "${path.module}/connect-grafana.sh"
  file_permission = "0755"
}

resource "local_file" "connect_tidash_script" {
  content = templatefile("${path.module}/files/connect-tidash.sh.tpl", {
    aws_region          = var.aws_region
    bastion_instance_id = module.ec2_bastion.id
    nlb_internal_tidb   = module.nlb_internal_tidb.lb_dns_name
    ssm_login_role_arn  = aws_iam_role.ssm_login.arn
  })
  filename        = "${path.module}/connect-tidash.sh"
  file_permission = "0755"
}
