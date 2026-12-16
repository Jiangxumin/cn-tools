#!/usr/bin/env bash
#
# 12_install_agnocast.sh
#
# 原版手动安装步骤，来源：
#   - ansible/roles/agnocast/README.md
#   - ansible/roles/agnocast/tasks/main.yaml
#   - ansible/roles/agnocast/defaults/main.yaml
#
# 用法: ./12_install_agnocast.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

agnocast_version="${AGNOCAST_VERSION:-2.4.1}"
agnocast_heaphook_package="${AGNOCAST_HEAPHOOK_PACKAGE:-agnocast-heaphook-v${agnocast_version}}"
agnocast_kmod_package="${AGNOCAST_KMOD_PACKAGE:-agnocast-kmod-v${agnocast_version}}"
agnocast_force_kmod_install="${AGNOCAST_FORCE_KMOD_INSTALL:-false}"

# Remove legacy agnocast PPA configuration (if exists)
if command -v add-apt-repository >/dev/null 2>&1; then
    sudo add-apt-repository --remove ppa:t4-system-software/agnocast -y || true
fi
sudo rm -f /etc/apt/sources.list.d/*agnocast*.list
sudo rm -f /etc/apt/trusted.gpg.d/*agnocast*.gpg

# Temporarily disable IPv6
ipv6_all="$(sysctl -n net.ipv6.conf.all.disable_ipv6)"
ipv6_default="$(sysctl -n net.ipv6.conf.default.disable_ipv6)"
restore_ipv6() {
    if [[ "${ipv6_all}" == "0" ]]; then
        sudo sysctl -w net.ipv6.conf.all.disable_ipv6=0 >/dev/null || true
    fi
    if [[ "${ipv6_default}" == "0" ]]; then
        sudo sysctl -w net.ipv6.conf.default.disable_ipv6=0 >/dev/null || true
    fi
}
trap restore_ipv6 EXIT
sudo sysctl -w net.ipv6.conf.all.disable_ipv6=1 >/dev/null
sudo sysctl -w net.ipv6.conf.default.disable_ipv6=1 >/dev/null

# Create /etc/apt/keyrings directory
sudo mkdir -p /etc/apt/keyrings
sudo chmod 0755 /etc/apt/keyrings

# Download agnocast PPA GPG key while IPv6 is disabled
sudo wget -O /tmp/agnocast-ppa.asc "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0xCFDB1950382092423DF37D3E075CD8B5C91E5ACA"

# Convert GPG key to binary format and install
sudo bash -c 'gpg --dearmor < /tmp/agnocast-ppa.asc > /etc/apt/keyrings/agnocast-ppa.gpg'
sudo chmod 0644 /etc/apt/keyrings/agnocast-ppa.gpg
sudo rm -f /tmp/agnocast-ppa.asc

# Verify GPG key fingerprint
gpg --show-keys /etc/apt/keyrings/agnocast-ppa.gpg | grep -q 'CFDB1950382092423DF37D3E075CD8B5C91E5ACA'

# Add agnocast repository
. /etc/os-release
sudo tee /etc/apt/sources.list.d/agnocast.sources > /dev/null <<SOURCES
Types: deb
URIs: http://ppa.launchpad.net/t4-system-software/agnocast/ubuntu
Suites: ${VERSION_CODENAME}
Components: main
Signed-By: /etc/apt/keyrings/agnocast-ppa.gpg
SOURCES
sudo chmod 0644 /etc/apt/sources.list.d/agnocast.sources

# Restore original IPv6 settings
restore_ipv6
trap - EXIT

# Update apt cache
sudo apt-get update

# Install agnocast heaphook
sudo apt-get install -y "${agnocast_heaphook_package}"

# Detect container environment
agnocast_is_container="false"
if systemd-detect-virt -c >/dev/null 2>&1; then
    agnocast_is_container="true"
    echo "WARNING: Running in container environment. Skipping agnocast-kmod installation." >&2
fi

# Handle kernel-related tasks (headers + kmod, non-container only)
if [[ "${agnocast_is_container}" == "false" || "${agnocast_force_kmod_install}" == "true" ]]; then
    kernel_version="$(uname -r)"
    if apt-cache search "^linux-headers-${kernel_version}$" | grep -q "linux-headers-${kernel_version}"; then
        sudo apt-get install -y "linux-headers-${kernel_version}" || true
    else
        echo "WARNING: linux-headers-${kernel_version} package not found. The agnocast-kmod installation may fail." >&2
    fi

    if ! dkms status "agnocast/${agnocast_version}" 2>/dev/null | grep -q 'installed'; then
        sudo apt-get purge -y "${agnocast_kmod_package}" || true
        sudo apt-get install -y "${agnocast_kmod_package}" || true
    fi

    # Ensure agnocast module is loaded at boot via modules-load.d
    printf 'agnocast\n' | sudo tee /etc/modules-load.d/agnocast.conf > /dev/null
fi
