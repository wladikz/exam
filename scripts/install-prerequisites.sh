#!/usr/bin/env bash
set -euo pipefail

# Host prerequisites installer for this Vagrant-based lab.
# Targets Debian/Ubuntu-like systems and installs:
# - virtualization stack
# - Vagrant and helper tools
# - vagrant-salt plugin

REQUIRED_CMDS=(curl gpg)
VAGRANT_PLUGIN="vagrant-salt"

log() {
  printf '[INFO] %s\n' "$*"
}

warn() {
  printf '[WARN] %s\n' "$*" >&2
}

die() {
  printf '[ERROR] %s\n' "$*" >&2
  exit 1
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    die "Run as root (or with sudo), e.g.: sudo ./scripts/install-prerequisites.sh"
  fi
}

require_debian_family() {
  if [[ ! -f /etc/os-release ]]; then
    die "Cannot detect OS. /etc/os-release is missing."
  fi

  # shellcheck disable=SC1091
  source /etc/os-release

  if [[ "${ID_LIKE:-}" != *debian* && "${ID:-}" != "debian" && "${ID:-}" != "ubuntu" ]]; then
    die "This installer currently supports Debian/Ubuntu hosts only."
  fi
}

check_required_commands() {
  local cmd
  for cmd in "${REQUIRED_CMDS[@]}"; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
      die "Missing required command: ${cmd}"
    fi
  done
}

install_base_packages() {
  log "Installing base host packages"
  apt-get update
  apt-get install -y --no-install-recommends \
    ca-certificates \
    apt-transport-https \
    software-properties-common \
    lsb-release \
    gnupg \
    curl \
    jq \
    wget \
    git \
    make \
    build-essential \
    dkms
}

install_virtualbox_if_missing() {
  if command -v VBoxManage >/dev/null 2>&1; then
    log "VirtualBox is already installed"
    return
  fi

  log "Installing VirtualBox from distro repository"
  apt-get install -y virtualbox virtualbox-dkms
}

install_vagrant_if_missing() {
  if command -v vagrant >/dev/null 2>&1; then
    log "Vagrant is already installed"
    return
  fi

  log "Installing Vagrant from HashiCorp apt repository"
  wget -qO- https://apt.releases.hashicorp.com/gpg | gpg --dearmor >/usr/share/keyrings/hashicorp-archive-keyring.gpg
  echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com ${VERSION_CODENAME} main" >/etc/apt/sources.list.d/hashicorp.list
  apt-get update
  apt-get install -y vagrant
}

install_vagrant_plugin() {
  if ! command -v vagrant >/dev/null 2>&1; then
    die "vagrant is not installed; cannot install plugin ${VAGRANT_PLUGIN}"
  fi

  if vagrant plugin list | awk '{print $1}' | grep -qx "${VAGRANT_PLUGIN}"; then
    log "Vagrant plugin ${VAGRANT_PLUGIN} already installed"
    return
  fi

  log "Installing Vagrant plugin: ${VAGRANT_PLUGIN}"
  vagrant plugin install "${VAGRANT_PLUGIN}"
}

post_checks() {
  log "Running post-install checks"

  vagrant --version || die "vagrant check failed"
  VBoxManage --version || die "VirtualBox check failed"
  vagrant plugin list | grep -E "^${VAGRANT_PLUGIN} \(" >/dev/null || die "${VAGRANT_PLUGIN} plugin missing"

  log "Host prerequisites installation completed successfully"
}

main() {
  require_root
  require_debian_family
  check_required_commands
  install_base_packages
  install_virtualbox_if_missing
  install_vagrant_if_missing
  install_vagrant_plugin
  post_checks
}

main "$@"
