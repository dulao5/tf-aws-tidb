global:
  user: "ec2-user"
  group: "ec2-user"
  ssh_port: 22
  deploy_dir: "/tidb-deploy"
  data_dir: "/data"
  arch: "arm64"

monitored:
  node_exporter_port: 9100
  blackbox_exporter_port: 9115
  deploy_dir: "/tidb-deploy/monitored-9100"
  data_dir: "/data/monitored-9100"
  log_dir: "/tidb-deploy/monitored-9100/log"

# Colocated m8g.4xlarge (16 vCPU / 64 GiB RAM, 500GB gp3 8000 IOPS) x 3 across 3 AZs:
# tiproxy + tidb + tikv + pd on each tidb-node; monitoring + grafana + alertmanager on bastion.
server_configs:
  tidb:
    performance.server-memory-quota: 17179869184 # 16GiB (colocated budget on 64GiB node)
    mem-quota-query: 2147483648                  # 2GiB
    graceful-wait-before-shutdown: 30
  tikv:
    memory-usage-limit: "32GB"
    storage.block-cache.capacity: "20GB"
    storage.io-rate-limit.max-bytes-per-sec: 524288000 # 500MB/s (gp3 throughput)
    backup.num-threads: 4
    backup.s3-multi-part-size: "30MB"
  pd:
    replication.location-labels: ["zone", "host"]
  tiproxy:
    balance.policy: "location"
    proxy.graceful-wait-before-shutdown: 30

pd_servers:
%{ for node in tidb_nodes ~}
  - host: ${node.ip}
    deploy_dir: "/tidb-deploy/pd-2379"
    data_dir: "/data/pd-2379"
%{ endfor ~}

tidb_servers:
%{ for node in tidb_nodes ~}
  - host: ${node.ip}
    port: 4000
    status_port: 10080
    deploy_dir: "/tidb-deploy/tidb-4000"
    config:
      labels:
        zone: "${node.az}"
%{ endfor ~}

tikv_servers:
%{ for node in tidb_nodes ~}
  - host: ${node.ip}
    port: 20160
    status_port: 20180
    deploy_dir: "/tidb-deploy/tikv-20160"
    data_dir: "/data/tikv-20160"
    config:
      server.labels:
        zone: "${node.az}"
        host: "${node.ip}"
%{ endfor ~}

tiproxy_servers:
%{ for node in tidb_nodes ~}
  - host: ${node.ip}
    port: 6000
    status_port: 3080
    deploy_dir: "/tidb-deploy/tiproxy-6000"
    config:
      labels:
        zone: "${node.az}"
%{ endfor ~}

monitoring_servers:
  - host: ${monitor_private_ip}
    deploy_dir: "/tidb-deploy/prometheus-9090"
    data_dir: "/data/prometheus-9090"

grafana_servers:
  - host: ${monitor_private_ip}
    port: 3000
    deploy_dir: "/tidb-deploy/grafana-3000"

alertmanager_servers:
  - host: ${monitor_private_ip}
    deploy_dir: "/tidb-deploy/alertmanager-9093"
    data_dir: "/data/alertmanager-9093"
