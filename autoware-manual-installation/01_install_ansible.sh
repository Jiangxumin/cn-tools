#!/usr/bin/env bash
#
# 01_install_ansible.sh
#
# 原版手动安装步骤，来源：ansible/README.md
#   - #ansible-installation
#   - #install-ansible-collections
#
# 用法: ./01_install_ansible.sh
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

# Remove apt installed ansible (In Ubuntu 22.04, ansible the version is old)
sudo apt-get purge -y ansible

# Install pipx
sudo apt-get -y update
sudo apt-get -y install pipx

# Add pipx to the system PATH
python3 -m pipx ensurepath
export PATH="${PIPX_BIN_DIR:-$HOME/.local/bin}:${PATH}"

# Install ansible
pipx install --include-deps --force "ansible==10.*"

# Install ansible collections
cd "${REPO_ROOT}"
ansible-galaxy collection install -f -r "ansible-galaxy-requirements.yaml"
