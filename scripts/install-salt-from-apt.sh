#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# Clean up stale SaltStack Launchpad PPA entries left by legacy bootstrap runs.
rm -f /etc/apt/sources.list.d/saltstack-ubuntu-salt-*.list /etc/apt/sources.list.d/saltstack-ubuntu-salt-*.sources || true
if [[ -f /etc/apt/sources.list ]]; then
  sed -i '/ppa\.launchpadcontent\.net\/saltstack\/salt/d' /etc/apt/sources.list || true
fi
for list_file in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
  [[ -e "${list_file}" ]] || continue
  sed -i '/ppa\.launchpadcontent\.net\/saltstack\/salt/d' "${list_file}" || true
done

install -d -m 0755 /etc/apt/keyrings
curl -fsSL "https://packages.broadcom.com/artifactory/api/security/keypair/public/repositories/saltproject-deb" \
  -o /etc/apt/keyrings/saltproject-archive-keyring.asc

cat > /etc/apt/sources.list.d/saltproject.list <<'EOF'
deb [signed-by=/etc/apt/keyrings/saltproject-archive-keyring.asc] https://packages.broadcom.com/artifactory/saltproject-deb/ stable main
EOF

packages=(salt-minion)
if [[ "${INSTALL_SALT_MASTER:-0}" == "1" ]]; then
  packages+=(salt-master)
fi

apt-get update -y
apt-get install -y --no-install-recommends "${packages[@]}"

if [[ -n "${SALT_MINION_MASTER:-}" || -n "${SALT_MINION_ID:-}" ]]; then
  mkdir -p /etc/salt/minion.d
  {
    echo "# Managed by scripts/install-salt-from-apt.sh"
    [[ -n "${SALT_MINION_MASTER:-}" ]] && echo "master: ${SALT_MINION_MASTER}"
    [[ -n "${SALT_MINION_ID:-}" ]] && echo "id: ${SALT_MINION_ID}"
    [[ "${SALT_FILE_CLIENT_LOCAL:-0}" == "1" ]] && echo "file_client: local"
    if [[ -n "${SALT_GRAIN_ROLE:-}" ]]; then
      echo "grains:"
      echo "  role: ${SALT_GRAIN_ROLE}"
    fi
    if [[ -n "${SALT_STATE_ROOT:-}" ]]; then
      echo "file_roots:"
      echo "  base:"
      echo "    - ${SALT_STATE_ROOT}"
    fi
    if [[ -n "${SALT_PILLAR_ROOT:-}" ]]; then
      echo "pillar_roots:"
      echo "  base:"
      echo "    - ${SALT_PILLAR_ROOT}"
    fi
  } > /etc/salt/minion.d/99-vagrant-preseed.conf
fi

if dpkg -s salt-minion >/dev/null 2>&1; then
  systemctl enable salt-minion || true
  systemctl restart salt-minion || true
fi

if dpkg -s salt-master >/dev/null 2>&1; then
  systemctl enable salt-master || true
  systemctl restart salt-master || true
fi
