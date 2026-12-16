#!/usr/bin/env bash
#
# 13_install_the_autoware_rviz_theme.sh
#
# 原版手动安装步骤，来源：
#   - ansible/roles/qt5ct_setup/README.md
#   - ansible/roles/qt5ct_setup/tasks/main.yml
#   - ansible/roles/qt5ct_setup/files/{autoware.qss,qt5ct.conf,autoware-rviz-icons}
#
# 用法: ./13_install_the_autoware_rviz_theme.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
ROLE_FILES="${REPO_ROOT}/ansible/roles/qt5ct_setup/files"

if [[ ! -d "${ROLE_FILES}" ]]; then
    echo "ERROR: role files not found: ${ROLE_FILES}" >&2
    exit 1
fi

# Install qt5ct and rsync
sudo apt-get update
sudo apt-get install -y qt5ct rsync

# Remove qt5ct from auto-start
sudo rm -f /etc/X11/Xsession.d/99qt5ct

# Set up the qt5ct config directory
qt5ct_config_dir="${HOME}/.config/qt5ct"
qt5ct_icons_path="${qt5ct_config_dir}/autoware-rviz-icons"
mkdir -p "${qt5ct_config_dir}/qss"

# Remove autoware-rviz-icons folder if it exists
rm -rf "${qt5ct_icons_path}"

# Copy autoware-rviz-icons to the qt5ct config directory
rsync -a "${ROLE_FILES}/autoware-rviz-icons/" "${qt5ct_icons_path}/"

# Fix the paths in the qss file and copy autoware.qss
sed "s|/icons_path/|${qt5ct_icons_path}/|g" "${ROLE_FILES}/autoware.qss" > "${qt5ct_config_dir}/qss/autoware.qss"
chmod 0644 "${qt5ct_config_dir}/qss/autoware.qss"

# Fix the paths in the config file and copy qt5ct.conf
sed "s|autoware_stylesheet_path|${qt5ct_config_dir}/qss/autoware.qss|g" "${ROLE_FILES}/qt5ct.conf" > "${qt5ct_config_dir}/qt5ct.conf"
chmod 0644 "${qt5ct_config_dir}/qt5ct.conf"

echo "Autoware RViz theme installed. For manual RViz2 runs: export QT_QPA_PLATFORMTHEME=qt5ct"
