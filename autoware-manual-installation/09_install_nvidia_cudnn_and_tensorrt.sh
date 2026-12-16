#!/usr/bin/env bash
#
# 09_install_nvidia_cudnn_and_tensorrt.sh
#
# 原版手动安装步骤，来源：ansible/roles/tensorrt/README.md#manual-installation
# 上游已在 commit 723b97a（chore: remove cudnn dependency）移除 cuDNN 依赖，
# 当前 README 的 Manual Installation 只安装 TensorRT。
#
# 用法: ./09_install_nvidia_cudnn_and_tensorrt.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

# Set up the environment variables
# Version selection from ansible/roles/tensorrt/defaults/main.yaml:
#   Ubuntu 24.04                  -> 10.13.3.9-1+cuda13.0
#   Ubuntu 22.04 + aarch64        -> 10.3.0.26-1+cuda12.5
#   Ubuntu 22.04 + x86_64/others  -> 10.8.0.43-1+cuda12.8
. /etc/os-release
if [[ "$(uname -m)" == "aarch64" ]]; then
    if [[ "${VERSION_ID:-}" == "24.04" ]]; then
        tensorrt_version='10.13.3.9-1+cuda13.0'
    else
        tensorrt_version='10.3.0.26-1+cuda12.5'
    fi
else
    if [[ "${VERSION_ID:-}" == "24.04" ]]; then
        tensorrt_version='10.13.3.9-1+cuda13.0'
    else
        tensorrt_version='10.8.0.43-1+cuda12.8'
    fi
fi

# Install TensorRT
sudo apt-get install -y \
libnvinfer10=${tensorrt_version} \
libnvinfer-plugin10=${tensorrt_version} \
libnvonnxparsers10=${tensorrt_version} \
libnvinfer-dev=${tensorrt_version} \
libnvinfer-plugin-dev=${tensorrt_version} \
libnvinfer-headers-dev=${tensorrt_version} \
libnvinfer-headers-plugin-dev=${tensorrt_version} \
libnvonnxparsers-dev=${tensorrt_version}

sudo apt-mark hold \
libnvinfer10 \
libnvinfer-plugin10 \
libnvonnxparsers10 \
libnvinfer-dev \
libnvinfer-plugin-dev \
libnvonnxparsers-dev \
libnvinfer-headers-dev \
libnvinfer-headers-plugin-dev
