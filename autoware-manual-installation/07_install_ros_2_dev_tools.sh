#!/usr/bin/env bash
#
# 07_install_ros_2_dev_tools.sh
#
# 原版手动安装步骤，来源：ansible/roles/ros2_dev_tools/README.md#manual-installation
# 参考：https://docs.ros.org/en/humble/Installation/Alternatives/Ubuntu-Development-Setup.html
#
# 用法: ./07_install_ros_2_dev_tools.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

sudo apt update && sudo apt install -y \
  python3-colcon-mixin \
  python3-flake8-docstrings \
  python3-pip \
  python3-pytest-cov \
  python3-flake8-blind-except \
  python3-flake8-builtins \
  python3-flake8-class-newline \
  python3-flake8-comprehensions \
  python3-flake8-deprecated \
  python3-flake8-import-order \
  python3-flake8-quotes \
  python3-pytest-repeat \
  python3-pytest-rerunfailures \
  build-essential \
  cmake \
  git \
  python3-setuptools \
  python3-bloom \
  python3-colcon-common-extensions \
  python3-colcon-mixin \
  python3-rosdep \
  python3-vcs2l \
  wget

# Initialize rosdep
if [[ ! -f /etc/ros/rosdep/sources.list.d/20-default.list ]]; then
    sudo rosdep init
fi
rosdep update
