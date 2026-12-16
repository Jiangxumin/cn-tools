#!/usr/bin/env bash
#
# 14_download_the_artifacts.sh
#
# 原版手动安装步骤，来源：
#   - ansible/roles/artifacts/README.md
#   - ansible/roles/artifacts/tasks/main.yaml
#   - ansible/roles/artifacts/defaults/main.yaml
#   - ansible/roles/huggingface_cli/README.md
#
# 用法: ./14_download_the_artifacts.sh
#
set -euo pipefail

usage() {
    sed -n '2,/^set -euo pipefail/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' | sed '/^$/d'
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

# Install pipx if it is absent, then install huggingface_hub for the hf CLI
if ! command -v pipx >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y pipx
fi
pipx install --force "huggingface_hub==1.*"
export PATH="${PIPX_BIN_DIR:-${HOME}/.local/bin}:${PATH}"

data_dir="${DATA_DIR:-${HOME}/autoware_data/ml_models}"
mkdir -p "${data_dir}"

download_artifact() {
    local repo="$1"
    local revision="$2"
    local dest="${3:-$1}"
    hf download "AutowareFoundation/${repo}" --revision "${revision}" --local-dir "${data_dir}/${dest}"
}

# Download the model bundles from Hugging Face
download_artifact yabloc_pose_initializer v1.0
download_artifact bevfusion v2.0
download_artifact camera_streampetr v1.0
download_artifact tensorrt_bevdet v1.0
download_artifact image_projection_based_fusion v5.0
download_artifact lidar_apollo_instance_segmentation v1.0
download_artifact lidar_centerpoint v4.1
download_artifact lidar_transfusion v2.1
# Also holds the whole_image_traffic_light_detector models.
download_artifact tensorrt_yolox v1.0
download_artifact traffic_light_classifier v4.0
# Each diffusion_planner version is a tag on one repository.
download_artifact diffusion_planner v3.0 diffusion_planner/v3.0
download_artifact diffusion_planner v3.1 diffusion_planner/v3.1
download_artifact diffusion_planner v4.0 diffusion_planner/v4.0
download_artifact diffusion_planner v5.0 diffusion_planner/v5.0
# The local directory is vad, not tensorrt_vad.
download_artifact tensorrt_vad v0.1 vad/v0.1
download_artifact traffic_light_fine_detector v3.0
download_artifact simpl_prediction v0.1
download_artifact ptv3 v0.1.1
download_artifact lidar_frnet v2.0
download_artifact calibration_status_classifier v2.0
