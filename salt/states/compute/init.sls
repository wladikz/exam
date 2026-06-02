{% set slurm = salt['pillar.get']('slurm', {}) %}
{% set secrets = salt['pillar.get']('secrets', {}) %}
{% set munge_key = secrets.get('munge_key', 'change-me-munge-key') %}

include:
  - compute.observability
  - compute.slurm_job_reporter
  - compute.gateway

compute-packages:
  pkg.installed:
    - pkgs:
      - salt-minion
      - munge
      - curl

compute-salt-apply-on-boot-unit:
  file.managed:
    - name: /etc/systemd/system/compute-salt-apply-on-boot.service
    - mode: '0644'
    - contents: |
        [Unit]
        Description=Re-apply compute Salt state on boot
        Wants=network-online.target vagrant.mount artifacts.mount
        After=network-online.target local-fs.target vagrant.mount artifacts.mount
        RequiresMountsFor=/vagrant /artifacts

        [Service]
        Type=oneshot
        ExecStart=/usr/bin/salt-call --local --file-root=/vagrant/salt/states --pillar-root=/vagrant/salt/pillar state.apply compute

        [Install]
        WantedBy=multi-user.target

compute-systemd-reload:
  cmd.wait:
    - name: systemctl daemon-reload
    - watch:
      - file: compute-salt-apply-on-boot-unit

compute-install-slurm-debs:
  cmd.run:
    - name: |
        set -euo pipefail
        policy_rc=/usr/sbin/policy-rc.d
        policy_backup=

        cleanup() {
          if [[ -n "$policy_backup" && -e "$policy_backup" ]]; then
            mv "$policy_backup" "$policy_rc"
          else
            rm -f "$policy_rc"
          fi
        }

        if [[ -e "$policy_rc" ]]; then
          policy_backup=$(mktemp)
          cp -a "$policy_rc" "$policy_backup"
        fi

        trap cleanup EXIT

        cat > "$policy_rc" <<'EOF'
        #!/bin/sh
        exit 101
        EOF
        chmod 0755 "$policy_rc"

        mapfile -t debs < <(find /artifacts -maxdepth 1 -type f -name '*.deb' ! -name '*-dbgsym_*' | sort)
        if [[ -z "${debs[*]-}" ]]; then
          echo "No Slurm DEB artifacts found in /artifacts"
          exit 1
        fi
        apt-get update
        apt-get install -y --no-install-recommends "${debs[@]}"
        touch /var/lib/slurm-artifacts-installed-compute
    - shell: /bin/bash
    - creates: /var/lib/slurm-artifacts-installed-compute

compute-slurm-group:
  group.present:
    - name: slurm
    - system: True

compute-slurm-user:
  user.present:
    - name: slurm
    - system: True
    - gid: slurm
    - home: /var/lib/slurm
    - createhome: False
    - shell: /usr/sbin/nologin
    - require:
      - group: compute-slurm-group

compute-munge-key:
  file.managed:
    - name: /etc/munge/munge.key
    - user: munge
    - group: munge
    - mode: '0400'
    - contents: |
        {{ munge_key }}
    - require:
      - pkg: compute-packages

compute-slurm-conf:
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
      - cmd: compute-install-slurm-debs

compute-spool-dir:
  file.directory:
    - name: /var/spool/slurmd
    - mode: '0755'

munge-service:
  service.running:
    - name: munge
    - enable: True
    - watch:
      - file: compute-munge-key

salt-minion-service:
  service.running:
    - name: salt-minion
    - enable: True

slurmd-service:
  service.running:
    - name: slurmd
    - enable: True
    - require:
      - cmd: compute-install-slurm-debs
      - file: compute-slurm-conf
      - service: munge-service
      - cmd: compute-slurmd-directory-owner

compute-slurmd-directory-owner:
  cmd.run:
    - name: install -d -m 0755 -o slurm -g slurm /var/spool/slurmd
    - require:
      - cmd: compute-install-slurm-debs
      - user: compute-slurm-user
    - watch:
      - file: compute-spool-dir

compute-salt-apply-on-boot-service:
  service.enabled:
    - name: compute-salt-apply-on-boot
    - require:
      - file: compute-salt-apply-on-boot-unit
      - cmd: compute-systemd-reload
