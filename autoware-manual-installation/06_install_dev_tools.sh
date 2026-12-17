#!/usr/bin/env bash
#
# 06_install_dev_tools.sh
#
# 原版手动安装步骤，来源：ansible/roles/dev_tools/README.md#manual-installation
#
# 用法: ./06_install_dev_tools.sh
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

# Install the tools
sudo apt-get update

sudo apt install -y pipx

sudo apt install -y golang
sudo apt install -y "ros-${rosdistro}-plotjuggler-ros"
sudo apt install -y git-lfs

# Setup Git LFS
git lfs install

pipx install pre-commit
pipx install clang-format
