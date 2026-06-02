slurm:
  cluster_name: lab-cluster
  controller_ip: 192.168.56.10
  compute_cpus: 2
  compute_memory: 4096
  compute_ip: 192.168.56.12
  auto_key_reconcile_minions:
    - compute
  controller_node_exporter_image: quay.io/prometheus/node-exporter:v1.8.2
  grafana_host: grafana.local
  gateway_host: metrics-gateway.local
  gateway_url: http://192.168.56.12:30100
