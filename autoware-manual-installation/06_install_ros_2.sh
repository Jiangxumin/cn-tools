#!/usr/bin/env bash
#
# 06_install_ros_2.sh
#
# 原版手动安装步骤，来源：ansible/roles/ros2/README.md#manual-installation
# 参考：https://docs.ros.org/en/humble/Installation/Ubuntu-Install-Debians.html
#
# 用法: ./06_install_ros_2.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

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
sudo curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key -o /usr/share/keyrings/ros-archive-keyring.gpg

# Add the ROS 2 apt repository to your sources list
echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu $(source /etc/os-release && echo $UBUNTU_CODENAME) main" | sudo tee /etc/apt/sources.list.d/ros2.list > /dev/null

# Update apt repository caches
sudo apt update

# Desktop Install
sudo apt install -y "ros-${rosdistro}-${ros2_installation_type}"

# Environment setup
line="source /opt/ros/${rosdistro}/setup.bash"
grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
