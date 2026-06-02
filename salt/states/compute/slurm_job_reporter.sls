{% set gateway_url = salt['pillar.get']('slurm:gateway_url', 'http://192.168.56.12:30100') %}

slurm-job-report-package:
  pkg.installed:
    - pkgs:
      - cron
      - stress-ng
      - jq
      - curl

slurm-job-report-script:
  file.managed:
    - name: /usr/local/bin/slurm-job-load.sh
    - mode: '0755'
    - source: salt://compute/files/slurm-job-load.sh.j2
    - template: jinja

slurm-job-report-submit:
  file.managed:
    - name: /usr/local/bin/slurm-job-submit.sh
    - mode: '0755'
    - contents: |
        #!/usr/bin/env bash
        set -euo pipefail

        JOB_SCRIPT="/usr/local/bin/slurm-job-load.sh"
        if [[ ! -x "${JOB_SCRIPT}" ]]; then
          echo "Missing job script: ${JOB_SCRIPT}" >&2
          exit 1
        fi

        sbatch --job-name=slurm-load-bridge --output=/var/log/slurm/slurm-load-%j.log --wrap="${JOB_SCRIPT}"

slurm-job-report-cron:
  cron.present:
    - name: /usr/local/bin/slurm-job-submit.sh
    - identifier: slurm-job-report-submit
    - user: root
    - minute: '*/5'
    - require:
      - file: slurm-job-report-submit
      - file: slurm-job-report-script
      - pkg: slurm-job-report-package
