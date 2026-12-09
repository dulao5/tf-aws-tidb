#!/bin/sh

## create private key
#
terraform output -json | jq -r .tidb_bastion_keypair_private_key.value > ~/.ssh/tidb-test-bastion
chmod 600 ~/.ssh/tidb-test-bastion

ssh -i ~/.ssh/tidb-test-bastion ec2-user@${bastion_public_ip}

## tidb setup commands (on bastion)
#
# tiup cluster check tiup-topology.yaml
# tiup cluster check tiup-topology.yaml --apply

## cluster deploy (colocated tiproxy + tidb + tikv + pd on 3 nodes, monitoring on bastion)
#
# tiup cluster deploy <cluster-name> <version> tiup-topology.yaml
# tiup cluster start <cluster-name> --init

## connect tidb via NLB (NLB:4000 -> TiProxy:6000)
# mysql --user root --port 4000 --host ${nlb_internal_tidb} -p

## sysbench example (on bastion -> NLB:4000 -> TiProxy:6000)
# sysbench oltp_read_write --mysql-host=${nlb_internal_tidb} --mysql-port=4000 --mysql-user=root --mysql-db=sbtest --tables=16 --table-size=100000 --threads=64 prepare
