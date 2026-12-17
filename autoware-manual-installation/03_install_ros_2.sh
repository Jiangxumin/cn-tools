#!/usr/bin/env bash
#
# 03_install_ros_2.sh
#
# 原版手动安装步骤，来源：ansible/roles/ros2/README.md#manual-installation
# 参考：https://docs.ros.org/en/humble/Installation/Ubuntu-Install-Debians.html
#
# 用法: ./03_install_ros_2.sh [--source tuna|ustc|aliyun|official]
#
# 安装源（--source，默认 tuna）:
#   tuna      清华大学 TUNA 镜像
#   ustc      中国科学技术大学 USTC 镜像
#   aliyun    阿里云镜像
#   official  ROS 官方源 packages.ros.org
#
# 环境变量:
#   ROS_DISTRO=humble|jazzy          默认 humble
#   ROS2_INSTALLATION_TYPE=desktop|ros-base  默认 desktop
#
# 示例:
#   ./03_install_ros_2.sh
#   ./03_install_ros_2.sh --source ustc
#   ./03_install_ros_2.sh --source aliyun
#   ./03_install_ros_2.sh --source official
#   ROS_DISTRO=jazzy ./03_install_ros_2.sh --source tuna
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

source_name="tuna"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --source|--mirror)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: $1 需要一个参数（tuna|ustc|aliyun|official）" >&2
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
    tuna)
        repo_url="https://mirrors.tuna.tsinghua.edu.cn/ros2/ubuntu"
        key_url="https://mirrors.tuna.tsinghua.edu.cn/rosdistro/ros.key"
        ;;
    ustc)
        repo_url="https://mirrors.ustc.edu.cn/ros2/ubuntu"
        key_url="https://mirrors.ustc.edu.cn/rosdistro/ros.key"
        ;;
    aliyun)
        repo_url="https://mirrors.aliyun.com/ros2/ubuntu"
        key_url="https://mirrors.aliyun.com/rosdistro/ros.key"
        ;;
    official)
        repo_url="http://packages.ros.org/ros2/ubuntu"
        key_url="https://raw.githubusercontent.com/ros/rosdistro/master/ros.key"
        ;;
    *)
        echo "ERROR: 未知 ROS 安装源: ${source_name}（可选: tuna|ustc|aliyun|official）" >&2
        exit 2
        ;;
esac

# Choose your ROS distribution
rosdistro="${ROS_DISTRO:-humble}"  # or jazzy
ros2_installation_type="${ROS2_INSTALLATION_TYPE:-desktop}"

# Make sure that the Ubuntu Universe repository is enabled
if ! apt-cache policy | grep -q universe; then
    sudo apt install -y software-properties-common
    sudo add-apt-repository -y universe
fi

# Authorize the ROS 2 GPG key with apt
sudo apt update && sudo apt install -y curl gnupg lsb-release
sudo curl -fsSL "${key_url}" -o /usr/share/keyrings/ros-archive-keyring.gpg

# Add the ROS 2 apt repository to your sources list
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] ${repo_url} $(source /etc/os-release && echo $UBUNTU_CODENAME) main" | sudo tee /etc/apt/sources.list.d/ros2.list > /dev/null

# Update apt repository caches
sudo apt update

# Desktop Install
sudo apt install -y "ros-${rosdistro}-${ros2_installation_type}"

# Environment setup
line="source /opt/ros/${rosdistro}/setup.bash"
grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
