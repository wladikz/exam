{% set gateway_ns = 'metrics-gateway' %}
{% set gateway_host = salt['pillar.get']('slurm:gateway_host', 'metrics-gateway.local') %}
{% set kubeconfig = '/etc/rancher/k3s/k3s.yaml' %}

metrics-gateway-chart-dir:
  file.recurse:
    - name: /var/lib/metrics-gateway-chart
    - source: salt://compute/files/charts/metrics-gateway
    - makedirs: True

metrics-gateway-app-source:
  file.managed:
    - name: /var/lib/metrics-gateway-chart/app.py
    - source: salt://compute/files/metrics-gateway/app.py.j2
    - template: jinja
    - makedirs: True

metrics-gateway-app-configmap:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} kubectl create configmap metrics-gateway-app --from-file=app.py=/var/lib/metrics-gateway-chart/app.py -n {{ gateway_ns }} --dry-run=client -o yaml | KUBECONFIG={{ kubeconfig }} kubectl apply -f -
    - require:
      - file: metrics-gateway-app-source
      - cmd: metrics-gateway-namespace

metrics-gateway-namespace:
  cmd.run:
    - name: kubectl create namespace {{ gateway_ns }} --dry-run=client -o yaml | kubectl apply -f -
    - require:
      - cmd: k3s-install

metrics-gateway-install:
  cmd.run:
    - name: |
        KUBECONFIG={{ kubeconfig }} helm upgrade --install metrics-gateway /var/lib/metrics-gateway-chart -n {{ gateway_ns }}
    - require:
      - file: metrics-gateway-chart-dir
      - cmd: metrics-gateway-app-configmap
      - cmd: helm-install
      - cmd: metrics-gateway-namespace

metrics-gateway-host-note:
  cmd.run:
    - name: |
        echo "Metrics gateway is exposed on NodePort 30100 at http://{{ salt['pillar.get']('slurm:compute_ip', '192.168.56.12') }}:30100"
    - onchanges:
      - cmd: metrics-gateway-install
