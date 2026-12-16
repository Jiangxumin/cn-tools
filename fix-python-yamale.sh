#!/usr/bin/env bash
#
# fix-python-yamale.sh
#
# 为 rosdep 注册 python-yamale-pip。
#
# 背景：scenario_test_runner/package.xml 声明了 <depend>python-yamale-pip</depend>，
# 但基础 rosdep 索引里没有这个 key（`rosdep resolve python-yamale-pip` 报
# no rosdep rule），apt 也没有 python3-yamale 包。
#
# 上游 scenario_simulator 文档要求 `pip install yamale`，所以写入 pip 类型规则，
# 让 rosdep 自动执行 `pip install yamale`。
#
# 注意：pip 类型规则在 rosdep 里必须按 OS 列出（ubuntu / debian）。
# 只写 `pip:` 而没有 OS 层会报：
#   No definition ... for OS [ubuntu]
#
# 本地源单独放在 sources.list.d/50-autoware-local.list，不写入 20-default.list；
# rosdep_update_cn.bash 只重写 20-default.list，因此重跑镜像更新后本配置仍有效。
#
# 国内网络更新缓存建议用 rosdepc（rosdep 国内镜像版）：
#   sudo pip3 install rosdepc   # 未安装时
#   rosdepc update
#
# 用法: ./fix-python-yamale.sh [--help]

set -euo pipefail

ROSDEP_DIR="/etc/ros/rosdep"
LOCAL_DIR="$ROSDEP_DIR/local.d"
LOCAL_YAML="$LOCAL_DIR/autoware-extra.yaml"
SOURCES_DIR="$ROSDEP_DIR/sources.list.d"
SOURCES_FILE="$SOURCES_DIR/50-autoware-local.list"

info() { printf '[INFO] %s\n' "$*"; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'EOF'
用法: fix-python-yamale.sh [选项]

为 rosdep 注册 python-yamale-pip（pip install yamale），解决：
  Cannot locate rosdep definition for [python-yamale-pip]

写入（幂等）:
  /etc/ros/rosdep/local.d/autoware-extra.yaml
  /etc/ros/rosdep/sources.list.d/50-autoware-local.list

选项:
  -h, --help     显示本帮助

示例:
  ./fix-python-yamale.sh
  rosdepc update   # 国内网络（未安装 rosdepc 时: sudo pip3 install rosdepc）
  rosdep update    # 海外网络
  rosdep install -y --from-paths src --ignore-src --rosdistro "$ROS_DISTRO"
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "未知参数: $1（使用 --help 查看用法）"
            ;;
    esac
done

# ---- 前置检查 ----
if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    command -v sudo >/dev/null 2>&1 || die "需要 sudo 才能写入 $ROSDEP_DIR"
    SUDO=(sudo)
    # NOPASSWD 或已有缓存凭据时 sudo -n 直接通过；否则再让 sudo 交互验证密码。
    if ! sudo -n true 2>/dev/null; then
        sudo -v || die "sudo 验证失败"
    fi
fi

# ---- 写入本地 rosdep 规则 ----
# pip 规则必须带 OS 层；同时列出 ubuntu 和 debian 以兼容同源发行版。
"${SUDO[@]}" mkdir -p "$LOCAL_DIR"
"${SUDO[@]}" tee "$LOCAL_YAML" >/dev/null <<'EOF'
python-yamale-pip:
  ubuntu:
    pip:
      packages: [yamale]
  debian:
    pip:
      packages: [yamale]
EOF

# ---- 注册本地源（幂等，不覆盖同文件中的其他条目）----
"${SUDO[@]}" mkdir -p "$SOURCES_DIR"
if ! "${SUDO[@]}" grep -q "autoware-extra.yaml" "$SOURCES_FILE" 2>/dev/null; then
    printf 'yaml file://%s\n' "$LOCAL_YAML" \
        | "${SUDO[@]}" tee -a "$SOURCES_FILE" >/dev/null
fi

info "已写入 rosdep 本地定义: $LOCAL_YAML"
cat "$LOCAL_YAML"
info "已注册 rosdep 源: $SOURCES_FILE"
cat "$SOURCES_FILE"
info "已写入本地 rosdep 规则。"
if command -v rosdepc >/dev/null 2>&1; then
    info "国内网络请执行: rosdepc update"
else
    info "国内网络请安装 rosdepc 后执行: sudo pip3 install rosdepc && rosdepc update"
    info "或使用官方客户端: rosdep update"
fi
