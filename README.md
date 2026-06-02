# Vagrant Multi-Node Slurm + Salt Lab (Phases 1-5)

This workspace defines a 3-node Ubuntu 24.04 (Noble)-based lab:

- Vagrant box: `bento/ubuntu-24.04` (VirtualBox)

- `builder` (`192.168.56.11`): ephemeral Slurm package build node
- `controller` (`192.168.56.10`): Salt Master + Slurm controller/database host + monitoring host
- `compute` (`192.168.56.12`): Salt Minion + Slurm execution node + single-node K3s host

## What this lab delivers

- Private network with static IPs for all nodes
- `vagrant` Salt provisioner on controller and compute nodes
- Builder script that:
  - installs build dependencies
  - fetches latest Slurm release tag
  - builds split Debian packages (`.deb`) via `dpkg-buildpackage`
  - exports artifacts to shared `./artifacts`
  - shuts down automatically after completion
- SaltStack-managed controller/compute architecture (IaC)
   - Controller runs Salt Master with minion auto-accept enabled
   - Controller installs Podman and runs node-exporter as a container for metrics collection
   - Controller deploys MariaDB for Slurm accounting persistence
   - Shared Munge key synchronized via Salt Pillars
   - Slurm DEBs from `./artifacts` are installed on controller and compute

## Quick Start

1. Install host prerequisites (Debian/Ubuntu host):

   ```bash
   sudo ./scripts/install-prerequisites.sh
   ```

   For proxy and builder resource overrides, see the Environment variables section above.

## Bootstrap commands

From the repository root, use the top-level script to control the full lab.
This is the recommended path after prerequisites are installed:

```bash
./bootstrap.sh up
./bootstrap.sh clean
./bootstrap.sh --help
```

- `up` provisions builder, controller, then compute. The controller and compute nodes apply their own Salt states during provisioning, and both install a boot-time systemd unit that re-applies their role state after reboot.
- `clean` halts and destroys the lab in reverse order.
- `--help` prints the available commands and environment variables.

After `./bootstrap.sh up`, use these checks as needed:

```bash
vagrant status
ls -lh artifacts/
ls -lh logs/
tail -n 100 logs/builder-build-*.log
vagrant ssh controller -c "systemctl is-active salt-master munge mariadb slurmctld slurmdbd podman-node-exporter"
vagrant ssh compute -c "systemctl is-active salt-minion munge slurmd k3s"
vagrant ssh compute -c "kubectl get pods -A"
vagrant ssh compute -c "curl -k https://grafana.local/api/health"
vagrant ssh compute -c "curl -s http://192.168.56.12:30100/metrics | head"
```

## Architecture summary

- Phase 1: Build artifacts
   - Builder VM compiles Slurm split DEBs from the latest release tag.
   - Artifacts are exported to `./artifacts` and build logs to `./logs`.
- Phase 2: Configuration management
   - Controller is Salt Master and auto-accepts the compute minion.
   - MariaDB, Munge, Podman node-exporter, Slurm services, and Slurm DEBs are managed by Salt.
- Phase 3: Observability
   - Compute boots K3s and installs kube-prometheus-stack via Helm.
   - Grafana is exposed at `https://grafana.local`.
   - Node Exporter from controller and compute is scraped by Prometheus.
   - Grafana includes Node Exporter Full dashboard ID 1860 and a custom Live Slurm Job Load dashboard.
- Phase 4: Custom metrics gateway
   - K3s deploys a Python gateway with `PUT /update-metric` and `/metrics`.
   - The gateway stores the current metric state for Prometheus scraping.
- Phase 5: Functional validation
   - A recurring Slurm job script submits every 5 minutes.
   - Each job sends load samples to the gateway every 5 seconds.
   - Grafana visualizes the live Slurm job load.

## Files

- `Vagrantfile`
- `bootstrap.sh`
- `scripts/builder-build-slurm.sh`
- `scripts/configure-proxy.sh`
- `scripts/install-prerequisites.sh`
- `salt/states/top.sls`
- `salt/states/controller/init.sls`
- `salt/states/compute/init.sls`
- `salt/pillar/top.sls`
- `salt/pillar/slurm.sls`
- `salt/pillar/secrets.sls`
- `salt/minion`

## Phase details

### Phase 2 architecture

- Controller (`role=controller`)
   - Salt Master (`auto_accept: True`)
   - Podman-based node-exporter service (`podman-node-exporter`)
   - MariaDB + Slurm DB/user bootstrap
   - Slurm controller services (`slurmctld`, `slurmdbd`) installed from builder DEBs
- Compute (`role=compute`)
   - Salt Minion connected to controller
   - Slurm execute service (`slurmd`) installed from builder DEBs
   - K3s single-node service
- Shared security
   - `munge.key` distributed from Salt pillar secret to both nodes

### Phase 3 to 5 architecture

- Compute node
   - K3s server bootstrapped on the compute VM
   - kube-prometheus-stack installed via Helm
   - ingress-nginx installed to expose Grafana
   - Grafana configured with default `admin/admin` credentials
   - Node Exporter Full dashboard imported (ID 1860)
   - Live Slurm Job Load dashboard imported from the custom metrics gateway
- Metrics gateway
   - Helm chart deployed onto K3s from [salt/states/compute/files/charts/metrics-gateway](salt/states/compute/files/charts/metrics-gateway/Chart.yaml)
   - REST API exposes `PUT /update-metric` and `GET /metrics`
- Functional validation
   - Cron-driven Slurm job submits every 5 minutes
   - Job script pushes load samples to the gateway every 5 seconds
   - Grafana panels visualize the live job load and node exporter metrics

## Environment variables

These host environment variables are supported by `Vagrantfile`:

- `LAB_PROXY_URL`
   - Purpose: sets VM internet proxy for provisioning and package installs.
   - Default: `http://10.0.2.2:3128`
   - Behavior: if unreachable, provisioning falls back to direct internet access.
   - Disable explicitly: set to `off`.
   - Example:

      ```bash
      export LAB_PROXY_URL="http://192.168.56.1:3128"
      ```

      ```bash
      export LAB_PROXY_URL="off"
      ```

- `BUILDER_CPUS`
   - Purpose: sets vCPU count for the `builder` VM.
   - Default: `8`
   - Example:

      ```bash
      export BUILDER_CPUS="12"
      ```

- `BUILDER_MEMORY_MB`
   - Purpose: sets memory (MB) for the `builder` VM.
   - Default: `16384`
   - Example:

      ```bash
      export BUILDER_MEMORY_MB="24576"
      ```

Combined example for a single run:

```bash
LAB_PROXY_URL="http://192.168.56.1:3128" BUILDER_CPUS="12" BUILDER_MEMORY_MB="24576" vagrant up builder --provision
```

## Salt Pillars (sensitive data)

Sensitive values are defined in [salt/pillar/secrets.sls](salt/pillar/secrets.sls):

- `secrets.slurm_db_password`
- `secrets.munge_key`
- `secrets.grafana_user`
- `secrets.grafana_password`

Update these defaults before non-lab usage, then reprovision controller and compute.

## Cluster hostnames

Use these hostnames when browsing from your host workstation:

- `grafana.local` -> `192.168.56.12`
- `metrics-gateway.local` -> `192.168.56.12`

If your host does not resolve them automatically, add them to your workstation `/etc/hosts`.

## Notes

- Slurm DEB installation on controller/compute expects artifacts produced by the builder in `./artifacts`.
- The prerequisites script installs `VirtualBox`, `vagrant`, and the `vagrant-salt` plugin if missing.
- Builder logs are written to timestamped files under `./logs/` on the host.
- `bootstrap.sh` inherits `LAB_PROXY_URL`, `BUILDER_CPUS`, and `BUILDER_MEMORY_MB`.
- If you need to rebuild packages, remove old artifacts and re-run:

  ```bash
  rm -f artifacts/*
  vagrant up builder --provision
  ```
