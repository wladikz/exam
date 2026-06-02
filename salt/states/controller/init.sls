{% set slurm = salt['pillar.get']('slurm', {}) %}
{% set secrets = salt['pillar.get']('secrets', {}) %}
{% set db_name = secrets.get('slurm_db_name', 'slurm_acct_db') %}
{% set db_user = secrets.get('slurm_db_user', 'slurm') %}
{% set db_pass = secrets.get('slurm_db_password', 'change-me-slurm-db-password') %}
{% set munge_key = secrets.get('munge_key', 'change-me-munge-key') %}
{% set proxy_url = slurm.get('proxy_url', 'http://10.0.2.2:3128') %}
{% set no_proxy = slurm.get('no_proxy', 'localhost,127.0.0.1,::1,controller,compute,builder,192.168.56.0/24') %}
{% set exporter_image = slurm.get('controller_node_exporter_image', 'quay.io/prometheus/node-exporter:v1.8.2') %}
{% set proxy_enabled = proxy_url not in ('', 'off', 'OFF', None) %}
{% set auto_key_reconcile_minions = slurm.get('auto_key_reconcile_minions', ['compute']) %}

include:
  - controller.slurm_reporter


controller-packages:
  pkg.installed:
    - pkgs:
      - salt-master
      - salt-minion
      - munge
      - rsync
      - mariadb-server
      - python3-pymysql
      - podman

salt-master-auto-accept:
  file.managed:
    - name: /etc/salt/master.d/auto-accept.conf
    - contents: |
        auto_accept: True

salt-master-file-roots:
  file.managed:
    - name: /etc/salt/master.d/file-roots.conf
    - contents: |
        file_roots:
          base:
            - /srv/salt
        pillar_roots:
          base:
            - /srv/pillar

salt-master-sync-state-tree:
  cmd.run:
    - name: |
        mkdir -p /srv/salt /srv/pillar
        rsync -a --delete /vagrant/salt/states/ /srv/salt/
        rsync -a --delete /vagrant/salt/pillar/ /srv/pillar/
        chown -R root:salt /srv/salt /srv/pillar
        find /srv/salt /srv/pillar -type d -exec chmod 0750 {} +
        find /srv/salt /srv/pillar -type f -exec chmod 0640 {} +
    - unless: test ! -d /vagrant/salt

controller-munge-key:
  file.managed:
    - name: /etc/munge/munge.key
    - user: munge
    - group: munge
    - mode: '0400'
    - contents: |
        {{ munge_key }}
    - require:
      - pkg: controller-packages

controller-slurm-log-dir:
  file.directory:
    - name: /var/log/slurm
    - user: slurm
    - group: slurm
    - mode: '0755'
    - require:
      - user: controller-slurm-user

slurm-spool-dirs:
  file.directory:
    - names:
      - /var/spool/slurmctld
      - /var/spool/slurmd
    - user: slurm
    - group: slurm
    - mode: '0755'
    - require:
      - user: controller-slurm-user

controller-slurm-conf:
  file.managed:
    - name: /etc/slurm/slurm.conf
    - makedirs: True
    - mode: '0644'
    - contents: |
        ClusterName={{ slurm.get('cluster_name', 'lab-cluster') }}
        SlurmctldHost=controller
        SlurmUser=slurm
        SlurmdUser=root
        AuthType=auth/munge
        MpiDefault=none
        ProctrackType=proctrack/cgroup
        ReturnToService=2
        SlurmctldPidFile=/run/slurmctld.pid
        SlurmdPidFile=/run/slurmd.pid
        SlurmctldPort=6817
        SlurmdPort=6818
        StateSaveLocation=/var/spool/slurmctld
        SlurmdSpoolDir=/var/spool/slurmd
        SwitchType=switch/none
        TaskPlugin=task/affinity
        SelectType=select/cons_tres
        SelectTypeParameters=CR_Core
        SchedulerType=sched/backfill
        AccountingStorageType=accounting_storage/slurmdbd
        AccountingStorageHost=controller
        NodeName=compute CPUs={{ slurm.get('compute_cpus', 2) }} RealMemory={{ slurm.get('compute_memory', 4096) }} State=UNKNOWN
        PartitionName=debug Nodes=compute Default=YES MaxTime=INFINITE State=UP
    - require:
      - cmd: controller-install-slurm-debs
      - user: controller-slurm-user

controller-slurmdbd-conf:
  file.managed:
    - name: /etc/slurm/slurmdbd.conf
    - makedirs: True
    - user: slurm
    - group: slurm
    - mode: '0600'
    - contents: |
        AuthType=auth/munge
        DbdHost=controller
        DbdPort=6819
        SlurmUser=slurm
        DebugLevel=info
        LogFile=/var/log/slurm/slurmdbd.log
        PidFile=/run/slurmdbd.pid
        StorageType=accounting_storage/mysql
        StorageHost=localhost
        StorageUser={{ db_user }}
        StoragePass={{ db_pass }}
        StorageLoc={{ db_name }}
    - require:
      - cmd: controller-install-slurm-debs
      - user: controller-slurm-user

controller-install-slurm-debs:
  cmd.run:
    - name: |
        set -euo pipefail
        mapfile -t debs < <(find /artifacts -maxdepth 1 -type f -name '*.deb' ! -name '*-dbgsym_*' | sort)
        if [[ -z "${debs[*]-}" ]]; then
          echo "No Slurm DEB artifacts found in /artifacts"
          exit 1
        fi
        apt-get update
        apt-get install -y --no-install-recommends "${debs[@]}"
        touch /var/lib/slurm-artifacts-installed-controller
    - shell: /bin/bash
    - creates: /var/lib/slurm-artifacts-installed-controller

controller-slurm-group:
  group.present:
    - name: slurm
    - system: True

controller-slurm-user:
  user.present:
    - name: slurm
    - system: True
    - gid: slurm
    - home: /var/lib/slurm
    - createhome: False
    - shell: /usr/sbin/nologin
    - require:
      - group: controller-slurm-group

mariadb-service:
  service.running:
    - name: mariadb
    - enable: True

controller-mariadb-slurm-db:
  cmd.run:
    - name: |
        mariadb -e "CREATE DATABASE IF NOT EXISTS {{ db_name }};"
        mariadb -e "CREATE USER IF NOT EXISTS '{{ db_user }}'@'localhost' IDENTIFIED BY '{{ db_pass | replace("'", "''") }}';"
        mariadb -e "ALTER USER '{{ db_user }}'@'localhost' IDENTIFIED BY '{{ db_pass | replace("'", "''") }}';"
        mariadb -e "GRANT ALL PRIVILEGES ON {{ db_name }}.* TO '{{ db_user }}'@'localhost'; FLUSH PRIVILEGES;"
    - require:
      - service: mariadb-service

controller-node-exporter-legacy-service:
  service.dead:
    - name: prometheus-node-exporter
    - enable: False

controller-node-exporter-unit:
  file.managed:
    - name: /etc/systemd/system/podman-node-exporter.service
    - mode: '0644'
    - contents: |
        [Unit]
        Description=Podman Node Exporter container
        Wants=network-online.target
        After=network-online.target

        [Service]
        Type=simple
        Restart=always
        RestartSec=5
      {% if proxy_enabled %}
        Environment="HTTP_PROXY={{ proxy_url }}"
        Environment="HTTPS_PROXY={{ proxy_url }}"
        Environment="NO_PROXY={{ no_proxy }}"
        Environment="http_proxy={{ proxy_url }}"
        Environment="https_proxy={{ proxy_url }}"
        Environment="no_proxy={{ no_proxy }}"
      {% endif %}
        ExecStartPre=-/usr/bin/podman rm -f controller-node-exporter
        ExecStart=/usr/bin/podman run --name controller-node-exporter --network host --pid host -v /:/host:ro,rslave {{ exporter_image }} --path.rootfs=/host
        ExecStop=/usr/bin/podman stop -t 10 controller-node-exporter

        [Install]
        WantedBy=multi-user.target

controller-systemd-reload:
  cmd.wait:
    - name: systemctl daemon-reload
    - watch:
      - file: controller-node-exporter-unit
      - file: controller-salt-minion-after-master
      - file: controller-salt-apply-on-boot-unit
      - file: controller-salt-key-reconcile-unit
      - file: controller-salt-key-reconcile-timer

controller-node-exporter-podman-service:
  service.running:
    - name: podman-node-exporter
    - enable: True
    - require:
      - pkg: controller-packages
      - file: controller-node-exporter-unit
      - cmd: controller-systemd-reload

controller-minion-conf:
  file.managed:
    - name: /etc/salt/minion.d/master.conf
    - contents: |
        master: 127.0.0.1
        id: controller
    - require:
      - pkg: controller-packages

controller-salt-apply-on-boot-unit:
  file.managed:
    - name: /etc/systemd/system/controller-salt-apply-on-boot.service
    - mode: '0644'
    - contents: |
        [Unit]
        Description=Re-apply controller Salt state on boot
        Wants=network-online.target salt-master.service
        After=network-online.target salt-master.service
        RequiresMountsFor=/vagrant /artifacts

        [Service]
        Type=oneshot
        ExecStart=/usr/bin/salt-call --local --file-root=/vagrant/salt/states --pillar-root=/vagrant/salt/pillar state.apply controller

        [Install]
        WantedBy=multi-user.target

controller-salt-key-reconcile-script:
  file.managed:
    - name: /usr/local/sbin/reconcile-salt-keys.sh
    - mode: '0755'
    - contents: |
        #!/usr/bin/env bash
        set -euo pipefail

        minions=(
        {% for minion in auto_key_reconcile_minions %}
          {{ minion }}
        {% endfor %}
        )

        keys_output="$(salt-key -L 2>/dev/null || true)"
        current_section=""

        while IFS= read -r line; do
          case "$line" in
            "Denied Keys:"*)
              current_section="denied"
              continue
              ;;
            "Unaccepted Keys:"*)
              current_section="unaccepted"
              continue
              ;;
            "Accepted Keys:"*|"Rejected Keys:"*)
              current_section="other"
              continue
              ;;
          esac

          key="$(echo "$line" | xargs)"
          if [[ -z "$key" ]]; then
            continue
          fi

          for minion in "${minions[@]}"; do
            if [[ "$key" != "$minion" ]]; then
              continue
            fi

            if [[ "$current_section" == "denied" ]]; then
              salt-key -d "$minion" -y >/dev/null
            fi

            if [[ "$current_section" == "unaccepted" ]]; then
              salt-key -a "$minion" -y >/dev/null
            fi
          done
        done <<< "$keys_output"

controller-salt-key-reconcile-unit:
  file.managed:
    - name: /etc/systemd/system/controller-salt-key-reconcile.service
    - mode: '0644'
    - contents: |
        [Unit]
        Description=Reconcile Salt keys for redeployed minions
        Wants=salt-master.service
        After=salt-master.service

        [Service]
        Type=oneshot
        ExecStart=/usr/local/sbin/reconcile-salt-keys.sh

controller-salt-key-reconcile-timer:
  file.managed:
    - name: /etc/systemd/system/controller-salt-key-reconcile.timer
    - mode: '0644'
    - contents: |
        [Unit]
        Description=Run Salt key reconciliation periodically

        [Timer]
        OnBootSec=30s
        OnUnitActiveSec=60s
        Unit=controller-salt-key-reconcile.service

        [Install]
        WantedBy=timers.target

controller-salt-minion-unit-override-dir:
  file.directory:
    - name: /etc/systemd/system/salt-minion.service.d
    - mode: '0755'

controller-salt-minion-after-master:
  file.managed:
    - name: /etc/systemd/system/salt-minion.service.d/after-master.conf
    - mode: '0644'
    - contents: |
        [Unit]
        Requires=salt-master.service
        After=salt-master.service
    - require:
      - file: controller-salt-minion-unit-override-dir

salt-master-service:
  service.running:
    - name: salt-master
    - enable: True
    - watch:
      - file: salt-master-auto-accept
      - file: salt-master-file-roots
      - cmd: salt-master-sync-state-tree

salt-minion-service:
  service.running:
    - name: salt-minion
    - enable: True
    - require:
      - service: salt-master-service
      - file: controller-minion-conf
      - cmd: controller-systemd-reload
    - watch:
      - file: controller-salt-minion-after-master

controller-salt-apply-on-boot-service:
  service.enabled:
    - name: controller-salt-apply-on-boot
    - require:
      - file: controller-salt-apply-on-boot-unit
      - cmd: controller-systemd-reload

controller-salt-key-reconcile-timer-service:
  service.running:
    - name: controller-salt-key-reconcile.timer
    - enable: True
    - require:
      - file: controller-salt-key-reconcile-script
      - file: controller-salt-key-reconcile-unit
      - file: controller-salt-key-reconcile-timer
      - cmd: controller-systemd-reload

munge-service:
  service.running:
    - name: munge
    - enable: True
    - watch:
      - file: controller-munge-key

slurmctld-service:
  service.running:
    - name: slurmctld
    - enable: True
    - require:
      - cmd: controller-install-slurm-debs
      - file: controller-slurm-conf
      - file: slurm-spool-dirs
      - file: controller-slurm-log-dir
      - service: munge-service

slurmdbd-service:
  service.running:
    - name: slurmdbd
    - enable: True
    - require:
      - cmd: controller-install-slurm-debs
      - file: controller-slurmdbd-conf
      - service: mariadb-service
      - cmd: controller-mariadb-slurm-db
      - service: munge-service

controller-slurm-directories-owner:
  cmd.run:
    - name: |
        install -d -m 0755 -o slurm -g slurm /var/spool/slurmctld /var/spool/slurmd /var/log/slurm
    - require:
      - cmd: controller-install-slurm-debs
      - user: controller-slurm-user
    - watch:
      - file: slurm-spool-dirs
      - file: controller-slurm-log-dir
