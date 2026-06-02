#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

log() {
  printf '[bootstrap] %s\n' "$*"
}

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf '[bootstrap] missing required command: %s\n' "$1" >&2
    exit 1
  fi
}

require_command vagrant

export LAB_PROXY_URL="${LAB_PROXY_URL:-http://10.0.2.2:3128}"
export BUILDER_CPUS="${BUILDER_CPUS:-8}"
export BUILDER_MEMORY_MB="${BUILDER_MEMORY_MB:-16384}"

usage() {
  cat <<'EOF'
Usage: ./bootstrap.sh [command]

Commands:
  up       Provision builder, controller, then compute (default)
  clean    Halt and destroy all Vagrant machines in this lab
  help     Show this help text

Environment variables:
  LAB_PROXY_URL       VM proxy endpoint, default: http://10.0.2.2:3128
  BUILDER_CPUS        Builder vCPU count, default: 8
  BUILDER_MEMORY_MB   Builder RAM in MB, default: 16384
EOF
}

clean_lab() {
  log "stopping compute"
  vagrant halt compute || true
  log "stopping controller"
  vagrant halt controller || true
  log "stopping builder"
  vagrant halt builder || true

  log "destroying compute"
  vagrant destroy -f compute || true
  log "destroying controller"
  vagrant destroy -f controller || true
  log "destroying builder"
  vagrant destroy -f builder || true

  log "clean complete"
}

command_name="${1:-up}"

case "${command_name}" in
  up)
    ;;
  clean)
    clean_lab
    exit 0
    ;;
  help|-h|--help)
    usage
    exit 0
    ;;
  *)
    printf '[bootstrap] unknown command: %s\n' "${command_name}" >&2
    usage >&2
    exit 1
    ;;
esac

log "starting builder provisioning"
vagrant up builder --provision

log "starting controller provisioning"
vagrant up controller --provision

log "starting compute provisioning"
vagrant up compute --provision

log "controller state is applied during controller provisioning"

# Wait for services to initialize (controller and compute minions/master)
log "waiting for salt services to initialize"
for attempt in $(seq 1 15); do
  controller_ready=false
  compute_ready=false

  if vagrant ssh controller -c "systemctl is-active salt-master >/dev/null 2>&1" >/dev/null 2>&1; then
    controller_ready=true
  fi

  if vagrant ssh compute -c "systemctl is-active salt-minion >/dev/null 2>&1" >/dev/null 2>&1; then
    compute_ready=true
  fi

  if [[ "${controller_ready}" == "true" ]] && [[ "${compute_ready}" == "true" ]]; then
    break
  fi

  if [[ "${attempt}" -eq 15 ]]; then
    printf '[bootstrap] salt services did not start in time (controller_ready=%s, compute_ready=%s)\n' "${controller_ready}" "${compute_ready}" >&2
    exit 1
  fi

  sleep 5
done

# Wait for minion to be accepted and respond to salt commands
log "waiting for compute minion to respond to salt commands"
for attempt in $(seq 1 40); do
  if vagrant ssh controller -c "sudo salt 'compute' test.ping --out=quiet 2>/dev/null | grep -q True" >/dev/null 2>&1; then
    log "compute minion is ready"
    break
  fi

  if [[ "${attempt}" -eq 40 ]]; then
    printf '[bootstrap] compute minion did not respond to salt commands in time\n' >&2
    printf '[bootstrap] debugging: salt key list\n' >&2
    vagrant ssh controller -c "sudo salt-key -L" >&2 || true
    exit 1
  fi

  if [[ $((attempt % 10)) -eq 0 ]]; then
    log "still waiting for minion response (attempt ${attempt}/40)"
  fi

  sleep 2
done

log "applying salt highstate from controller to compute role"
vagrant ssh controller -c "sudo salt -C 'G@role:compute' state.highstate"

log "bootstrap complete"
log "review artifacts in ./artifacts and logs in ./logs"
