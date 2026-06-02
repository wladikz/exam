{% set monitoring_ns = 'monitoring' %}
{% set grafana_user = salt['pillar.get']('secrets:grafana_user', 'admin') %}
{% set grafana_password = salt['pillar.get']('secrets:grafana_password', 'admin') %}
{% set controller_ip = salt['pillar.get']('slurm:controller_ip', '192.168.56.10') %}
{% set compute_ip = salt['pillar.get']('slurm:compute_ip', '192.168.56.12') %}
{% set grafana_host = salt['pillar.get']('slurm:grafana_host', 'grafana.local') %}
{% set kubeconfig = '/etc/rancher/k3s/k3s.yaml' %}

compute-observability-packages:
  pkg.installed:
    - pkgs:
      - prometheus-node-exporter
      - curl
      - jq
      - openssl
      - python3-yaml

k3s-install:
  cmd.run:
    - name: |
        curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="server --write-kubeconfig-mode 644" sh -
    - unless: test -x /usr/local/bin/k3s

k3s-service:
  service.running:
    - name: k3s
    - enable: True
    - require:
      - cmd: k3s-install

helm-install:
  cmd.run:
    - name: |
        if ! command -v helm >/dev/null 2>&1; then
          curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
        fi
    - unless: command -v helm >/dev/null 2>&1

monitoring-namespaces:
  cmd.run:
    - name: |
        kubectl create namespace {{ monitoring_ns }} --dry-run=client -o yaml | kubectl apply -f -
        kubectl create namespace ingress-nginx --dry-run=client -o yaml | kubectl apply -f -
    - require:
      - service: k3s-service
      - cmd: helm-install

helm-repos:
  cmd.run:
    - name: |
        helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
        helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
        helm repo update
    - unless: test -f /var/lib/helm-prometheus-community.repo
    - require:
      - cmd: helm-install

helm-repos-marker:
  file.managed:
    - name: /var/lib/helm-prometheus-community.repo
    - contents: 'initialized'
    - require:
      - cmd: helm-repos

node-exporter-service:
  service.running:
    - name: prometheus-node-exporter
    - enable: True
    - require:
      - pkg: compute-observability-packages

kube-prometheus-values:
  file.managed:
    - name: /var/lib/monitoring/kube-prometheus-stack-values.yaml
    - makedirs: True
    - source: salt://compute/files/kube-prometheus-stack-values.yaml
    - template: jinja
    - require:
      - cmd: monitoring-namespaces

prometheus-stack-install:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack -n {{ monitoring_ns }} -f /var/lib/monitoring/kube-prometheus-stack-values.yaml
    - require:
      - file: kube-prometheus-values
      - cmd: helm-repos
      - cmd: monitoring-namespaces

kube-prometheus-dashboard-1860:
  cmd.run:
    - name: |
        mkdir -p /var/lib/monitoring/dashboards
        curl -fsSL https://grafana.com/api/dashboards/1860/revisions/2/download -o /var/lib/monitoring/dashboards/node-exporter-full.json
        KUBECONFIG={{ kubeconfig }} kubectl -n {{ monitoring_ns }} create configmap node-exporter-full-dashboard --from-file=node-exporter-full.json=/var/lib/monitoring/dashboards/node-exporter-full.json --dry-run=client -o yaml | KUBECONFIG={{ kubeconfig }} kubectl apply --server-side --field-manager=salt -f -
    - unless: test -f /var/lib/monitoring/dashboards/node-exporter-full.json
    - require:
      - cmd: prometheus-stack-install

live-slurm-job-load-dashboard:
  file.managed:
    - name: /var/lib/monitoring/dashboards/live-slurm-job-load.json
    - makedirs: True
    - source: salt://compute/files/live-slurm-job-load-dashboard.json.j2
    - template: jinja
    - require:
      - cmd: prometheus-stack-install

live-slurm-job-load-dashboard-configmap:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} kubectl -n {{ monitoring_ns }} create configmap live-slurm-job-load-dashboard --from-file=live-slurm-job-load.json=/var/lib/monitoring/dashboards/live-slurm-job-load.json --dry-run=client -o yaml | KUBECONFIG={{ kubeconfig }} kubectl apply --server-side --field-manager=salt -f -
    - require:
      - file: live-slurm-job-load-dashboard
      - cmd: kube-prometheus-dashboard-1860

node-exporter-full-dashboard-configmap:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} kubectl -n {{ monitoring_ns }} label configmap node-exporter-full-dashboard grafana_dashboard=1 --overwrite
        KUBECONFIG={{ kubeconfig }} kubectl -n {{ monitoring_ns }} label configmap live-slurm-job-load-dashboard grafana_dashboard=1 --overwrite
    - require:
      - cmd: live-slurm-job-load-dashboard-configmap

grafana-cert:
  cmd.run:
    - name: |
        mkdir -p /var/lib/monitoring/certs
        if [[ ! -f /var/lib/monitoring/certs/grafana.crt ]]; then
          openssl req -x509 -nodes -newkey rsa:2048 -days 3650 \
            -subj "/CN={{ grafana_host }}" \
            -addext "subjectAltName=DNS:{{ grafana_host }}" \
            -keyout /var/lib/monitoring/certs/grafana.key \
            -out /var/lib/monitoring/certs/grafana.crt
        fi
          KUBECONFIG={{ kubeconfig }} kubectl -n {{ monitoring_ns }} create secret tls grafana-tls --cert=/var/lib/monitoring/certs/grafana.crt --key=/var/lib/monitoring/certs/grafana.key --dry-run=client -o yaml | KUBECONFIG={{ kubeconfig }} kubectl apply -f -
    - require:
      - cmd: prometheus-stack-install

grafana-ingress:
  cmd.run:
    - name: |
        cat <<'EOF' | KUBECONFIG={{ kubeconfig }} kubectl apply -f -
        apiVersion: networking.k8s.io/v1
        kind: Ingress
        metadata:
          name: grafana
          namespace: {{ monitoring_ns }}
        spec:
          ingressClassName: nginx
          tls:
            - hosts:
                - {{ grafana_host }}
              secretName: grafana-tls
          rules:
            - host: {{ grafana_host }}
              http:
                paths:
                  - path: /
                    pathType: Prefix
                    backend:
                      service:
                        name: kube-prometheus-stack-grafana
                        port:
                          number: 80
        EOF
    - require:
      - cmd: grafana-cert
      - cmd: prometheus-stack-install

ingress-nginx-install:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx -n ingress-nginx --set controller.service.type=LoadBalancer
    - require:
      - cmd: helm-repos
      - cmd: monitoring-namespaces

grafana-host-note:
  cmd.run:
    - name: |
        echo "Add to your host /etc/hosts: {{ compute_ip }} {{ grafana_host }}"
    - onchanges:
      - cmd: grafana-ingress
