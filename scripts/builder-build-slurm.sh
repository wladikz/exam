#!/usr/bin/env bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

ARTIFACT_DIR="/artifacts"
WORK_DIR="/tmp/slurm-build"
LOG_DIR="${BUILD_LOG_DIR:-/artifacts/logs}"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG_FILE="${LOG_DIR}/builder-build-${TIMESTAMP}.log"

mkdir -p "${ARTIFACT_DIR}" "${WORK_DIR}" "${LOG_DIR}"

exec > >(tee -a "${LOG_FILE}") 2>&1
echo "Build log file: ${LOG_FILE}"

git config --global advice.detachedHead false

# Ensure optional Ubuntu package components are enabled on fresh images.
if [[ -f /etc/os-release ]]; then
  # shellcheck disable=SC1091
  source /etc/os-release
  if [[ "${ID:-}" == "ubuntu" ]]; then
    apt-get update
    apt-get install -y --no-install-recommends software-properties-common
    add-apt-repository -y restricted || true
    add-apt-repository -y universe || true
    add-apt-repository -y multiverse || true
  fi
fi

apt-get update
apt-get install -y --no-install-recommends \
  ca-certificates \
  curl \
  git \
  build-essential \
  devscripts \
  debhelper \
  fakeroot \
  equivs \
  pkg-config \
  rsync \
  python3 \
  python3-dev \
  libmunge-dev \
  libssl-dev \
  libpam0g-dev \
  libjson-c-dev \
  libhttp-parser-dev \
  libhwloc-dev \
  libnuma-dev \
  libreadline-dev \
  libfreeipmi-dev \
  libhdf5-dev \
  libyaml-dev \
  zlib1g-dev \
  liblz4-dev

# Optional feature dependencies. These may not exist on every mirror/repo,
# so install attempts are best-effort and must not fail the build.
OPTIONAL_PKGS=(
  libnvidia-ml-dev
  librocm-smi-dev
  liblevel-zero-dev
  libs2n-dev
  libcxi-dev
)

for pkg in "${OPTIONAL_PKGS[@]}"; do
  if apt-cache show "${pkg}" >/dev/null 2>&1; then
    apt-get install -y --no-install-recommends "${pkg}" || true
  else
    echo "Optional package not available on this system: ${pkg}"
  fi
done

resolve_slurm_tag() {
  local release_json api_tag git_tag

  # GitHub API can return 403 behind shared proxies/rate limits.
  release_json="$(curl -fsSL \
    -H 'Accept: application/vnd.github+json' \
    -H 'User-Agent: slurm-builder' \
    https://api.github.com/repos/SchedMD/slurm/releases/latest 2>/dev/null || true)"

  api_tag="$(printf '%s' "${release_json}" | python3 -c 'import json,sys
try:
    data=json.load(sys.stdin)
    print(data.get("tag_name", ""))
except Exception:
    print("")')"
  if [[ -n "${api_tag}" ]]; then
    printf '%s\n' "${api_tag}"
    return 0
  fi

  echo "GitHub API release lookup failed; falling back to git tag discovery"
  git_tag="$(git ls-remote --tags --refs https://github.com/SchedMD/slurm.git \
    | awk '{print $2}' \
    | sed 's#refs/tags/##' \
    | grep -E '^slurm-[0-9]+(-[0-9]+)+$' \
    | sort -V \
    | tail -n 1)"

  if [[ -n "${git_tag}" ]]; then
    printf '%s\n' "${git_tag}"
    return 0
  fi

  return 1
}

SLURM_TAG="$(resolve_slurm_tag || true)"
if [[ -z "${SLURM_TAG}" ]]; then
  echo "Unable to resolve latest Slurm release tag via API or git tags" >&2
  exit 1
fi

echo "Building Slurm release ${SLURM_TAG}"

cd "${WORK_DIR}"
rm -rf slurm
git clone --depth 1 --branch "${SLURM_TAG}" https://github.com/SchedMD/slurm.git
cd slurm

if [[ ! -f debian/control ]]; then
  echo "Debian packaging files are missing in this tag: ${SLURM_TAG}" >&2
  exit 1
fi

# Build dependency package from debian/control and install it.
mk-build-deps --install --remove --tool 'apt-get -o Debug::pkgProblemResolver=yes --no-install-recommends -y'

dpkg-buildpackage -b -uc -us

find "${WORK_DIR}" -maxdepth 1 -type f -name '*.deb' -exec cp -f {} "${ARTIFACT_DIR}/" \;
find "${WORK_DIR}" -maxdepth 1 -type f -name '*.changes' -exec cp -f {} "${ARTIFACT_DIR}/" \;

echo "Artifacts exported to ${ARTIFACT_DIR}:"
ls -1 "${ARTIFACT_DIR}" || true

echo "Builder complete. Scheduling shutdown."
(sleep 5; shutdown -h now) >/dev/null 2>&1 &
