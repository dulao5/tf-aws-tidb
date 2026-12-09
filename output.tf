output "vpc_id" {
  value = module.vpc.vpc_id
}

output "tidb_nodes" {
  description = "Private IPs of the 3 colocated TiDB nodes (tiproxy + tidb + tikv + pd)"
  value       = join("\n", module.ec2_internal_tidb[*].private_ip)
}

output "bastion_ip" {
  description = "Public IP of bastion (tiup + monitoring_servers + grafana + alertmanager + sysbench)"
  value       = module.ec2_bastion.public_ip
}

output "bastion_private_ip" {
  description = "Private IP of bastion (monitoring_servers host)"
  value       = module.ec2_bastion.private_ip
}

output "monitor" {
  value = module.ec2_bastion.private_ip
}

output "monitor-url" {
  value = module.ec2_bastion.private_dns
}

output "grafana_url" {
  value = module.api_gateway_grafana.api_endpoint
}

output "tidash_url" {
  value = "${module.api_gateway_tidash.api_endpoint}/dashboard/"
}

# tidb_bastion keypair private key
output "tidb_bastion_keypair_private_key" {
  value     = module.key_pair_tidb_bastion.private_key_openssh
  sensitive = true
}

output "nlb-endpoint" {
  value = module.nlb_internal_tidb.lb_dns_name
}
