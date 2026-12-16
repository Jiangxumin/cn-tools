#!/usr/bin/env bash
#
# 05_install_the_rmw_implementation.sh
#
# 原版手动安装步骤，来源：ansible/roles/rmw_implementation/README.md#manual-installation
#
# 用法: ./05_install_the_rmw_implementation.sh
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
rosdistro="${ROS_DISTRO:-humble}"  # or jazzy
rmw_implementation="${RMW_IMPLEMENTATION:-rmw_cyclonedds_cpp}"

# Install the RMW implementation
sudo apt update
sudo apt install -y "ros-${rosdistro}-${rmw_implementation//_/-}"

# (Optional) You set the default RMW implementation in the ~/.bashrc file.
line="export RMW_IMPLEMENTATION=${rmw_implementation}"
grep -qxF "${line}" "$HOME/.bashrc" 2>/dev/null || echo "${line}" >> "$HOME/.bashrc"
