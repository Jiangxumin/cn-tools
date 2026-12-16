#!/usr/bin/env bash
#
# 10_install_spconv.sh
#
# 原版手动安装步骤（对应 ansible/roles/spconv 的安装逻辑）：
#   - ansible/roles/spconv/README.md#manual-installation
#   - ansible/roles/spconv/tasks/main.yaml
#   - ansible/roles/spconv/defaults/main.yaml
#
# 用法: ./10_install_spconv.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

spconv_is_jetson="${SPCONV_IS_JETSON:-false}"
spconv_version="${SPCONV_VERSION:-2.3.8}"
spconv_cumm_version="${SPCONV_CUMM_VERSION:-0.5.3}"

. /etc/os-release
if [[ "${VERSION_ID:-}" == "24.04" ]]; then
    # 与 role 一致：cu130-rev1 发布前跳过 Ubuntu 24.04 的 spconv 安装
    echo "WARNING: spconv installation is skipped on Ubuntu 24.04 until cu130-rev1 release lands." >&2
    exit 0
fi
spconv_cuda_tag="cu128-rev1"

case "$(uname -m)" in
    x86_64)  spconv_normalized_arch="amd64" ;;
    aarch64) spconv_normalized_arch="arm64" ;;
    *)       spconv_normalized_arch="$(dpkg --print-architecture)" ;;
esac

spconv_arch_suffix=""
if [[ "${spconv_normalized_arch}" == "arm64" ]]; then
    if [[ "${spconv_is_jetson}" == "true" ]]; then
        spconv_arch_suffix="-jetson"
    else
        spconv_arch_suffix="-sbsa"
    fi
fi

base_url="https://github.com/autowarefoundation/spconv_cpp/releases/download/spconv_v${spconv_version}%2Bcumm_v${spconv_cumm_version}%2B${spconv_cuda_tag}"

# Download and install the cumm package
wget --timeout=300 -O /tmp/cumm.deb "${base_url}/cumm_${spconv_cumm_version}_${spconv_normalized_arch}${spconv_arch_suffix}.deb"
sudo apt-get install -y /tmp/cumm.deb

# Download and install the spconv package
wget --timeout=300 -O /tmp/spconv.deb "${base_url}/spconv_${spconv_version}_${spconv_normalized_arch}${spconv_arch_suffix}.deb"
sudo apt-get install -y /tmp/spconv.deb
