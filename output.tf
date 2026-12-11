output "vpc_id" {
  value = module.vpc.vpc_id
}

output "tidb_nodes" {
  description = "Private IPs of the 3 colocated TiDB nodes (tiproxy + tidb + tikv + pd)"
  value       = join("\n", module.ec2_internal_tidb[*].private_ip)
}

output "bastion_private_ip" {
  description = "Private IP of bastion (no public IP; SSM only)"
  value       = module.ec2_bastion.private_ip
}

output "monitor" {
  value = module.ec2_bastion.private_ip
}

output "monitor-url" {
  value = module.ec2_bastion.private_dns
}

output "nlb-endpoint" {
  value = module.nlb_internal_tidb.lb_dns_name
}

output "bastion_instance_id" {
  description = "EC2 Instance ID of bastion for AWS SSM Session Manager"
  value       = module.ec2_bastion.id
}

output "tidb_node_instance_ids" {
  description = "Map of private IP to EC2 Instance ID for the 3 TiDB nodes"
  value = {
    for instance in module.ec2_internal_tidb :
    instance.private_ip => instance.id
  }
}

output "ssm_login_role_arn" {
  description = "Owner-restricted IAM Role ARN for AWS SSM Session Manager login"
  value       = aws_iam_role.ssm_login.arn
}

output "ssm_login_bastion_cmd" {
  description = "AWS SSM Session Manager interactive login to bastion as ec2-user"
  value       = "aws ssm start-session --region ${var.aws_region} --target ${module.ec2_bastion.id} --document-name AWS-StartInteractiveCommand --parameters 'command=sudo su - ec2-user'"
}

output "ssm_port_forward_grafana_cmd" {
  description = "Forward Grafana (bastion:3000) to localhost:13000 via AWS SSM"
  value       = "aws ssm start-session --region ${var.aws_region} --target ${module.ec2_bastion.id} --document-name AWS-StartPortForwardingSession --parameters '{\"portNumber\":[\"3000\"],\"localPortNumber\":[\"13000\"]}'"
}

output "ssm_port_forward_tidash_cmd" {
  description = "Forward TiDB Dashboard (NLB:2379) to localhost:12379 via AWS SSM"
  value       = "aws ssm start-session --region ${var.aws_region} --target ${module.ec2_bastion.id} --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters '{\"host\":[\"${module.nlb_internal_tidb.lb_dns_name}\"],\"portNumber\":[\"2379\"],\"localPortNumber\":[\"12379\"]}'"
}
