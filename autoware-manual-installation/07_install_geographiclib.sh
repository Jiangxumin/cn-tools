#!/usr/bin/env bash
#
# 07_install_geographiclib.sh
#
# 原版手动安装步骤，来源：ansible/roles/geographiclib/README.md#manual-installation
#
# 用法: ./07_install_geographiclib.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

sudo apt update
sudo apt install -y geographiclib-tools

# Add EGM2008 geoid grid to geographiclib
sudo geographiclib-get-geoids egm2008-1
