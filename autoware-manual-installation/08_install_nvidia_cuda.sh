#!/usr/bin/env bash
#
# 08_install_nvidia_cuda.sh
#
# 原版手动安装步骤，来源：ansible/roles/cuda/README.md#manual-installation
# 参考：https://docs.nvidia.com/cuda/cuda-installation-guide-linux/index.html
#
# 用法: ./08_install_nvidia_cuda.sh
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

wget -O /tmp/cuda-keyring_1.1-1_all.deb "https://developer.download.nvidia.com/compute/cuda/repos/${os}/${arch_dir}/cuda-keyring_1.1-1_all.deb"
sudo dpkg -i /tmp/cuda-keyring_1.1-1_all.deb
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
