#!/usr/bin/env bash
set -euo pipefail

# Minimal bootstrap script for Vagrant Salt provisioner on Ubuntu 24.04.
# The legacy upstream script used by some plugin versions targets a removed PPA.

export DEBIAN_FRONTEND=noninteractive

master_addr=""
minion_id=""
install_master=false
install_minion=true

while getopts ":A:i:MNPCSFDnvc:h" opt; do
  case "${opt}" in
    A)
      master_addr="${OPTARG}"
      ;;
    i)
      minion_id="${OPTARG}"
      ;;
    M)
      install_master=true
      ;;
    N)
      install_minion=false
      ;;
    # Accepted for compatibility with Vagrant/legacy bootstrap arguments.
    P|C|S|F|D|n|v|c|h)
      ;;
    :)
      echo "Missing argument for option -${OPTARG}" >&2
      exit 1
      ;;
    \?)
      # Ignore unknown options to remain forward-compatible with provisioner args.
      ;;
  esac
done
shift $((OPTIND - 1))

# install_type and optional install args are intentionally ignored.

# Configure the official Salt repository with a pinned signing key.
install -d -m 0755 /etc/apt/keyrings
curl -fsSL "https://packages.broadcom.com/artifactory/api/security/keypair/public/repositories/saltproject-deb" \
  -o /etc/apt/keyrings/saltproject-archive-keyring.asc
cat > /etc/apt/sources.list.d/saltproject.list <<'EOF'
deb [signed-by=/etc/apt/keyrings/saltproject-archive-keyring.asc] https://packages.broadcom.com/artifactory/saltproject-deb/ stable main
EOF

apt-get update -y

packages=()
if ${install_minion}; then
  packages+=(salt-minion)
fi
if ${install_master}; then
  packages+=(salt-master)
fi

# Keep behavior sensible when no explicit role flags were passed.
if [[ ${#packages[@]} -eq 0 ]]; then
  packages+=(salt-minion)
fi

apt-get install -y "${packages[@]}"

if [[ -n "${master_addr}" || -n "${minion_id}" ]]; then
  mkdir -p /etc/salt/minion.d
  {
    echo "# Managed by scripts/bootstrap-salt-noble.sh"
    [[ -n "${master_addr}" ]] && echo "master: ${master_addr}"
    [[ -n "${minion_id}" ]] && echo "id: ${minion_id}"
  } > /etc/salt/minion.d/99-vagrant-bootstrap.conf
fi

if dpkg -s salt-minion >/dev/null 2>&1; then
  systemctl enable salt-minion || true
  systemctl restart salt-minion || true
fi

if dpkg -s salt-master >/dev/null 2>&1; then
  systemctl enable salt-master || true
  systemctl restart salt-master || true
fi

echo "Salt bootstrap completed using Ubuntu packages."