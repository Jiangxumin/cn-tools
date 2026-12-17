#!/usr/bin/env bash
#
# 09_install_nvidia_cudnn_and_tensorrt.sh
#
# 原版手动安装步骤，来源：ansible/roles/tensorrt/README.md#manual-installation
# 上游已在 commit 723b97a（chore: remove cudnn dependency）移除 cuDNN 依赖，
# 当前 README 的 Manual Installation 只安装 TensorRT。
#
# 用法: ./09_install_nvidia_cudnn_and_tensorrt.sh [--source cn|global|URL]
#
# 安装源（--source，默认 cn）:
#   cn              NVIDIA 中国 CDN: https://developer.download.nvidia.cn（推荐）
#   global          官方源: https://developer.download.nvidia.com（别名: official）
#   URL             自定义镜像/代理根地址，对应 https://developer.download.nvidia.com 的根，
#                   例如 https://mirror.example.com/nvidia
#                   脚本会拼接 /compute/cuda/repos/<os>/<arch>/...
#
# 说明:
#   - TensorRT 包位于 NVIDIA CUDA apt 仓库；脚本会安装/更新 cuda-keyring，
#     把 apt 源改写为所选安装源，然后执行 apt-get update。
#   - NVIDIA 中国 CDN 的 CUDA apt 仓库位于 developer.download.nvidia.cn；
#     repo.download.nvidia.cn 仅提供 baseos 仓库，不提供 /compute/cuda/repos 路径（404）。
#
# 示例:
#   ./09_install_nvidia_cudnn_and_tensorrt.sh
#   ./09_install_nvidia_cudnn_and_tensorrt.sh --source global
#   ./09_install_nvidia_cudnn_and_tensorrt.sh --source https://mirror.example.com/nvidia
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

source_name="cn"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --source|--mirror)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: $1 需要一个参数（cn|global|<镜像根地址>）" >&2
                exit 2
            fi
            source_name="$2"
            shift 2
            ;;
        --source=*|--mirror=*)
            source_name="${1#*=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: 未知参数: $1（使用 --help 查看用法）" >&2
            exit 2
            ;;
    esac
done

case "${source_name}" in
    cn|china|nvidia-cn|developer.download.nvidia.cn|repo.download.nvidia.cn|\
    https://developer.download.nvidia.cn|https://repo.download.nvidia.cn)
        repo_base="https://developer.download.nvidia.cn"
        ;;
    global|official|developer.download.nvidia.com|\
    https://developer.download.nvidia.com)
        repo_base="https://developer.download.nvidia.com"
        ;;
    http://*|https://*)
        repo_base="${source_name%/}"
        ;;
    *)
        echo "ERROR: 未知 NVIDIA CUDA 安装源: ${source_name}（可选: cn|global|<http(s)://镜像根地址>）" >&2
        exit 2
        ;;
esac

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

case "${VERSION_ID:-}" in
    24.04) os="ubuntu2404" ;;
    *)     os="ubuntu2204" ;;
esac
arch_dir=$(
  case "$(dpkg --print-architecture)" in
    amd64) echo x86_64 ;;
    aarch64) echo arm64 ;;
    *) echo "$(dpkg --print-architecture)";;
  esac
)

repo_url="${repo_base}/compute/cuda/repos/${os}/${arch_dir}"
keyring_deb="/tmp/cuda-keyring_1.1-1_all.deb"

echo "Using NVIDIA CUDA source: ${source_name} (${repo_url})"
if ! wget -O "${keyring_deb}" "${repo_url}/cuda-keyring_1.1-1_all.deb"; then
    echo "ERROR: 下载 cuda-keyring 失败: ${repo_url}/cuda-keyring_1.1-1_all.deb" >&2
    echo "       可尝试 --source global，或指定可用的代理镜像根地址" >&2
    exit 1
fi
sudo dpkg -i "${keyring_deb}"

# cuda-keyring 会把 apt 源固定写为官方地址，这里改写为所选安装源
repo_base_sed="${repo_base//&/\\&}"
for f in /etc/apt/sources.list.d/cuda-*.list /etc/apt/sources.list.d/cuda-*.sources; do
    [[ -f "${f}" ]] || continue
    sudo sed -i "s|https://developer.download.nvidia.com|${repo_base_sed}|g" "${f}"
done

sudo apt-get update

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
