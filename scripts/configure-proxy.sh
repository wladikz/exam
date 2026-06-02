#!/usr/bin/env bash
set -euo pipefail

PROXY_URL="${PROXY_URL:-http://10.0.2.2:3128}"
NO_PROXY="${NO_PROXY:-localhost,127.0.0.1,::1,192.168.56.0/24}"

clear_proxy_settings() {
  rm -f /etc/apt/apt.conf.d/99proxy
  rm -f /etc/profile.d/proxy.sh

  if [[ -f /etc/environment ]]; then
    sed -i '/^http_proxy=/d;/^https_proxy=/d;/^HTTP_PROXY=/d;/^HTTPS_PROXY=/d;/^no_proxy=/d;/^NO_PROXY=/d' /etc/environment
  fi

  git config --global --unset http.proxy || true
  git config --global --unset https.proxy || true
}

proxy_reachable() {
  local proxy_no_scheme proxy_hostport proxy_host proxy_port
  proxy_no_scheme="${PROXY_URL#*://}"
  proxy_hostport="${proxy_no_scheme%%/*}"

  if [[ "${proxy_hostport}" == *"@"* ]]; then
    proxy_hostport="${proxy_hostport##*@}"
  fi

  proxy_host="${proxy_hostport%%:*}"
  proxy_port="${proxy_hostport##*:}"
  if [[ "${proxy_hostport}" == "${proxy_port}" ]]; then
    proxy_port="3128"
  fi

  timeout 2 bash -c "cat < /dev/null > /dev/tcp/${proxy_host}/${proxy_port}" >/dev/null 2>&1
}

echo "Configuring VM proxy: ${PROXY_URL}"

if [[ -z "${PROXY_URL}" || "${PROXY_URL}" == "off" ]]; then
  echo "Proxy disabled by configuration; using direct internet access"
  clear_proxy_settings
  exit 0
fi

if ! proxy_reachable; then
  echo "Proxy ${PROXY_URL} is unreachable; falling back to direct internet access"
  clear_proxy_settings
  exit 0
fi

cat >/etc/apt/apt.conf.d/99proxy <<EOF
Acquire::http::Proxy "${PROXY_URL}";
Acquire::https::Proxy "${PROXY_URL}";
EOF

cat >/etc/profile.d/proxy.sh <<EOF
export http_proxy="${PROXY_URL}"
export https_proxy="${PROXY_URL}"
export HTTP_PROXY="${PROXY_URL}"
export HTTPS_PROXY="${PROXY_URL}"
export no_proxy="${NO_PROXY}"
export NO_PROXY="${NO_PROXY}"
EOF

chmod 0644 /etc/profile.d/proxy.sh

if [[ -f /etc/environment ]]; then
  sed -i '/^http_proxy=/d;/^https_proxy=/d;/^HTTP_PROXY=/d;/^HTTPS_PROXY=/d;/^no_proxy=/d;/^NO_PROXY=/d' /etc/environment
fi

cat >>/etc/environment <<EOF
http_proxy="${PROXY_URL}"
https_proxy="${PROXY_URL}"
HTTP_PROXY="${PROXY_URL}"
HTTPS_PROXY="${PROXY_URL}"
no_proxy="${NO_PROXY}"
NO_PROXY="${NO_PROXY}"
EOF

# Also configure git for root-based build/provision steps.
git config --global http.proxy "${PROXY_URL}" || true
git config --global https.proxy "${PROXY_URL}" || true
