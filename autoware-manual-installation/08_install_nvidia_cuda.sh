#!/usr/bin/env bash
#
# 08_install_nvidia_cuda.sh
#
# 原版手动安装步骤，来源：ansible/roles/cuda/README.md#manual-installation
# 参考：https://docs.nvidia.com/cuda/cuda-installation-guide-linux/index.html
#
# 用法: ./08_install_nvidia_cuda.sh [--source cn|global|URL]
#
# 安装源（--source，默认 cn）:
#   cn              NVIDIA 中国 CDN: https://developer.download.nvidia.cn（推荐）
#   global          官方源: https://developer.download.nvidia.com（别名: official）
#   URL             自定义镜像/代理根地址，对应 https://developer.download.nvidia.com 的根，
#                   例如 https://mirror.example.com/nvidia
#                   脚本会拼接 /compute/cuda/repos/<os>/<arch>/...
#
# 说明:
#   - NVIDIA 中国 CDN 的 CUDA apt 仓库位于 developer.download.nvidia.cn；
#     repo.download.nvidia.cn 仅提供 baseos 仓库，不提供 /compute/cuda/repos 路径（404）。
#   - 安装 cuda-keyring 后，脚本会把其生成的 apt 源改写为所选源的地址。
#
# 示例:
#   ./08_install_nvidia_cuda.sh
#   ./08_install_nvidia_cuda.sh --source global
#   ./08_install_nvidia_cuda.sh --source https://mirror.example.com/nvidia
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
# Version selection from ansible/roles/cuda/defaults/main.yaml:
#   Ubuntu 22.04 -> CUDA 12.8 / ubuntu2204
#   Ubuntu 24.04 -> CUDA 13.0 / ubuntu2404
. /etc/os-release
case "${VERSION_ID:-}" in
    24.04)
        cuda_version="13.0"
        os="ubuntu2404"
        ;;
    *)
        cuda_version="12.8"
        os="ubuntu2204"
        ;;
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
cuda_version_dashed="${cuda_version//./-}"
sudo apt-get -y install "cuda-toolkit-${cuda_version_dashed}"

# NVIDIA driver
# Original README offers two choices:
#   ⚠️ this is the minimum version
#      sudo apt-get install -y cuda-drivers-570
#   ✅ latest version is OK
#      apt search '^nvidia-driver-[0-9]+'
#      sudo apt install nvidia-driver-580  # or whichever is latest
# Only install the minimum version when no NVIDIA driver is detected.
if ! command -v nvidia-smi >/dev/null 2>&1; then
    sudo apt-get install -y cuda-drivers-570
else
    echo "NVIDIA driver already installed: $(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -n1); skipping driver installation."
fi

# Perform the post installation actions
add_bashrc_line() {
    local line="$1"
    grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
}

add_bashrc_line 'export PATH=/usr/local/cuda/bin${PATH:+:${PATH}}'
add_bashrc_line 'export LD_LIBRARY_PATH=/usr/local/cuda/lib64${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}'

# GPU Vendors
# Create Vulkan directory
sudo mkdir -p /etc/vulkan/icd.d
sudo chmod 0755 /etc/vulkan/icd.d

# Create OpenGL directory
sudo mkdir -p /etc/glvnd/egl_vendor.d
sudo chmod 0755 /etc/glvnd/egl_vendor.d

# Create OpenCL directory
sudo mkdir -p /etc/OpenCL/vendors
sudo chmod 0755 /etc/OpenCL/vendors

# Download and set permissions for Vulkan GPU vendors JSON
sudo wget https://gitlab.com/nvidia/container-images/vulkan/raw/dc389b0445c788901fda1d85be96fd1cb9410164/nvidia_icd.json -O /etc/vulkan/icd.d/nvidia_icd.json
sudo chmod 0644 /etc/vulkan/icd.d/nvidia_icd.json

# Download and set permissions for OpenGL GPU vendors JSON
sudo wget https://gitlab.com/nvidia/container-images/opengl/raw/5191cf205d3e4bb1150091f9464499b076104354/glvnd/runtime/10_nvidia.json -O /etc/glvnd/egl_vendor.d/10_nvidia.json
sudo chmod 0644 /etc/glvnd/egl_vendor.d/10_nvidia.json

# Register and set permissions for OpenCL GPU vendors
sudo touch /etc/OpenCL/vendors/nvidia.icd
echo "libnvidia-opencl.so.1" | sudo tee /etc/OpenCL/vendors/nvidia.icd > /dev/null
sudo chmod 0644 /etc/OpenCL/vendors/nvidia.icd
