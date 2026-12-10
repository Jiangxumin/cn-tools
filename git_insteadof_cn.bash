#!/usr/bin/env bash
#
# git_insteadof_cn.bash
#
# 用 git 的 url.<本地路径>.insteadOf 把 GitHub 仓库指向本地镜像，
# 适用于“从网络好的电脑 clone --mirror，再把目录拷到本机”的离线安装场景。
#
# 写入的是系统级 /etc/gitconfig，Ansible 的 become(root) git 任务同样生效。
#
# 典型流程：
#   网络好的电脑:  ./git_insteadof_cn.bash clone-commands
#                  按输出把仓库 clone --mirror 到 ~/src
#   拷贝到本机:    ~/src 整个目录拷到目标机同一路径
#   本机检查:      ./git_insteadof_cn.bash check
#   本机应用:      ./git_insteadof_cn.bash apply
#   安装完成后:    ./git_insteadof_cn.bash undo
#
set -euo pipefail

DEFAULT_ROOT="${HOME}/src"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cn_tools"
DEFAULT_MAP="${CONFIG_DIR}/git-insteadof.map"
STATE_FILE="${CONFIG_DIR}/git-insteadof.applied"
ACADOS_REF="v0.5.3"
ACADOS_TERA_VERSION="v0.2.0"

BUILTIN_REPOS=(
    "acados|https://github.com/acados/acados.git"
    "blasfeo|https://github.com/giaf/blasfeo.git"
    "hpipm|https://github.com/giaf/hpipm.git"
    "qpoases|https://github.com/acados/qpoases.git"
    "Clarabel.cpp|https://github.com/acados/Clarabel.cpp.git"
    "test_data|https://github.com/acados/test_data.git"
    "embree|https://github.com/embree/embree.git"
)

if [[ $# -gt 0 ]]; then
    COMMAND="$1"
    shift
else
    COMMAND=""
fi
ROOT="$DEFAULT_ROOT"
MAP_FILE=""
STRICT=0
DRY_RUN=0
ADD_LOCAL=""
ADD_URL=""

info() { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
ok()   { printf '[ OK ] %s\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
    cat <<'EOF'
用法: git_insteadof_cn.bash <命令> [选项]

用 git 的 url.<本地路径>.insteadOf 把 GitHub 仓库指向本地镜像。
系统级 /etc/gitconfig，Ansible 的 become(root) git 任务同样生效。

命令:
  apply            应用映射（默认：内置 acados/子模块/embree + 映射文件）
  add LOCAL URL    添加一条映射到映射文件并立即应用
  check            检查本地镜像、acados v0.5.3 和 tera renderer
  list             列出系统 git 的 url.*.insteadOf 和本脚本记录
  undo             撤销本脚本之前应用的映射
  clone-commands   打印“网络好的电脑”上需要的 clone --mirror 命令

选项:
  --root DIR       本地镜像根目录，默认 ~/src
  --map FILE       只使用指定映射文件（替代内置列表和默认映射文件）
  --strict         有缺失的本地仓库时直接失败（默认跳过并警告）
  --dry-run        只打印将执行的操作，不修改系统配置
  -h, --help       显示本帮助

映射文件格式（每行，# 开头为注释）:
  本地仓库路径|GitHub URL
  /home/promote/src/embree|https://github.com/embree/embree.git

本地仓库可以是普通 clone，也可以是 git clone --mirror 生成的 *.git 目录。
默认会在 ROOT 下查找 <名字> 或 <名字>.git。

说明:
  - apply 会设置 protocol.file.allow=always（本地路径子模块需要），
    如果该值原本不是 always，undo 时会撤销。
  - clone-commands 会从 acados 的 .gitmodules 补充 Clarabel.cpp、test_data 等子模块；
    test_data 可能较大，--mirror 只拉 git 对象。

示例:
  ./git_insteadof_cn.bash clone-commands
  ./git_insteadof_cn.bash check
  ./git_insteadof_cn.bash apply
  ./git_insteadof_cn.bash apply --root /data/mirrors
  ./git_insteadof_cn.bash add /home/promote/src/embree https://github.com/embree/embree.git
  ./git_insteadof_cn.bash list
  ./git_insteadof_cn.bash undo
EOF
}

case "$COMMAND" in
    add)
        [[ $# -ge 2 ]] || die "add 需要 LOCAL 和 URL 两个参数"
        ADD_LOCAL="$1"
        ADD_URL="$2"
        shift 2
        ;;
    apply|check|list|undo|clone-commands) ;;
    -h|--help|help) usage; exit 0 ;;
    "") usage; exit 2 ;;
    *) die "未知命令: $COMMAND（--help 查看用法）" ;;
esac

while [[ $# -gt 0 ]]; do
    case "$1" in
        --root)
            [[ $# -ge 2 ]] || die "--root 需要一个参数"
            ROOT="$2"
            shift 2
            ;;
        --map)
            [[ $# -ge 2 ]] || die "--map 需要一个参数"
            MAP_FILE="$2"
            shift 2
            ;;
        --strict)
            STRICT=1
            shift
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "未知参数: $1（--help 查看用法）"
            ;;
    esac
done

[[ -n "$ROOT" ]] || die "--root 不能为空"

if [[ $EUID -eq 0 ]]; then
    SUDO=()
else
    SUDO=(sudo)
fi

need_sudo() {
    if [[ $EUID -eq 0 ]]; then
        return 0
    fi
    have sudo || die "需要 sudo 才能写入系统 git 配置"
    sudo -v || die "sudo 验证失败"
}

abs_path() { ( cd "$1" 2>/dev/null && pwd ); }

is_repo() { git -C "$1" rev-parse --git-dir >/dev/null 2>&1; }

find_repo() {
    local name="$1"
    if [[ -d "$ROOT/$name" ]] && is_repo "$ROOT/$name"; then
        printf '%s' "$ROOT/$name"
        return 0
    fi
    if [[ -d "$ROOT/$name.git" ]] && is_repo "$ROOT/$name.git"; then
        printf '%s' "$ROOT/$name.git"
        return 0
    fi
    return 1
}

# 输出映射行: 本地路径|GitHub URL
generate_builtin_map() {
    local entry name url path acados_path gm
    declare -A seen=()

    for entry in "${BUILTIN_REPOS[@]}"; do
        name="${entry%%|*}"
        url="${entry#*|}"
        if [[ -n "${seen[$url]:-}" ]]; then
            continue
        fi
        if path="$(find_repo "$name")"; then
            seen[$url]=1
            printf '%s|%s\n' "$(abs_path "$path")" "$url"
        else
            if [[ $STRICT -eq 1 ]]; then
                die "找不到本地镜像: $ROOT/$name 或 $ROOT/$name.git（$url）"
            fi
            warn "缺少本地镜像: $name（跳过 $url）" >&2
        fi
    done

    # 从 acados 的 .gitmodules 自动补齐子模块映射
    if acados_path="$(find_repo acados)" \
        && gm="$(git -C "$acados_path" show "${ACADOS_REF}:.gitmodules" 2>/dev/null)"; then
        while IFS= read -r url; do
            [[ "$url" == https://github.com/* ]] || continue
            if [[ -n "${seen[$url]:-}" ]]; then
                continue
            fi
            name="${url##*/}"
            name="${name%.git}"
            if path="$(find_repo "$name")"; then
                seen[$url]=1
                printf '%s|%s\n' "$(abs_path "$path")" "$url"
            else
                if [[ $STRICT -eq 1 ]]; then
                    die "找不到子模块镜像: $ROOT/$name 或 $ROOT/$name.git（$url）"
                fi
                warn "缺少子模块镜像: $name（跳过 $url）" >&2
            fi
        done < <(printf '%s\n' "$gm" | sed -n 's/^[[:space:]]*url = //p')
    fi
}

read_map_file() {
    local file="$1" line local_path url
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ -z "$line" || "$line" == \#* ]]; then
            continue
        fi
        if [[ "$line" != *"|"* ]]; then
            warn "忽略格式错误的映射行: $line" >&2
            continue
        fi
        local_path="${line%%|*}"
        url="${line#*|}"
        printf '%s|%s\n' "$local_path" "$url"
    done < "$file"
}

collect_mappings() {
    if [[ -n "$MAP_FILE" ]]; then
        [[ -f "$MAP_FILE" ]] || die "映射文件不存在: $MAP_FILE"
        read_map_file "$MAP_FILE"
        return 0
    fi
    generate_builtin_map
    if [[ -f "$DEFAULT_MAP" ]]; then
        read_map_file "$DEFAULT_MAP"
    fi
}

display_url_rewrites() {
    if have git; then
        info "系统 git 的 URL 改写（/etc/gitconfig）："
        git config --system --get-regexp '^url\.' 2>/dev/null | sed 's/^/  /' || true
    fi
}

do_apply() {
    local tmp_map applied_file line local_path url abs applied=0 backup_done=0
    have git || die "需要 git"
    if [[ $DRY_RUN -eq 0 ]]; then
        need_sudo
        local proto_state
        proto_state="$(git config --system --get protocol.file.allow 2>/dev/null || true)"
        if [[ "$proto_state" != "always" ]]; then
            "${SUDO[@]}" git config --system protocol.file.allow always
            mkdir -p "$CONFIG_DIR"
            : > "${CONFIG_DIR}/protocol.file.allow.set"
            info "已设置 protocol.file.allow=always（本地路径子模块需要；undo 会撤销）"
        fi
    fi

    tmp_map="$(mktemp)"
    applied_file="$(mktemp)"
    trap "rm -f '$tmp_map' '$applied_file'" EXIT
    collect_mappings > "$tmp_map"

    declare -A seen=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ -z "$line" || "$line" == \#* ]]; then
            continue
        fi
        if [[ "$line" != *"|"* ]]; then
            warn "忽略格式错误的映射: $line"
            continue
        fi
        local_path="${line%%|*}"
        url="${line#*|}"
        if [[ -n "${seen[$url]:-}" ]]; then
            continue
        fi
        seen[$url]=1

        if [[ ! -d "$local_path" ]] || ! is_repo "$local_path"; then
            if [[ $STRICT -eq 1 ]]; then
                die "本地仓库不存在或不是 git 仓库: $local_path（$url）"
            fi
            warn "跳过（本地仓库不存在）: $local_path -> $url"
            continue
        fi
        if [[ "$local_path" != /* ]]; then
            local_path="$(abs_path "$local_path")"
        fi
        abs="$(abs_path "$local_path")"

        if [[ $DRY_RUN -eq 1 ]]; then
            info "[dry-run] git config --system url.${abs}.insteadOf ${url}"
        else
            if [[ $backup_done -eq 0 && -f /etc/gitconfig && ! -f /etc/gitconfig.bak.cn_tools ]]; then
                "${SUDO[@]}" cp -a /etc/gitconfig /etc/gitconfig.bak.cn_tools
                info "已备份 /etc/gitconfig -> /etc/gitconfig.bak.cn_tools"
            fi
            backup_done=1
            "${SUDO[@]}" git config --system "url.${abs}.insteadOf" "$url"
            # Ansible 的 git 以 root 运行，本地镜像属于普通用户；
            # 不加 safe.directory 会报 "detected dubious ownership"。
            if ! "${SUDO[@]}" git config --system --get-all safe.directory 2>/dev/null | grep -qxF "$abs"; then
                "${SUDO[@]}" git config --system --add safe.directory "$abs"
            fi
            ok "已映射: $url -> $abs"
        fi
        printf '%s|%s\n' "$abs" "$url" >> "$applied_file"
        applied=$((applied + 1))
    done < "$tmp_map"

    if [[ $DRY_RUN -eq 0 ]]; then
        if [[ $applied -gt 0 ]]; then
            mkdir -p "$CONFIG_DIR"
            cp "$applied_file" "$STATE_FILE"
            info "已记录 $applied 条映射到 $STATE_FILE"
        else
            warn "没有应用任何映射"
        fi
    fi

    rm -f "$tmp_map" "$applied_file"
    trap - EXIT
    info "完成。Ansible 的 root git 会使用这些改写；撤销命令：$(basename "$0") undo"
}

do_add() {
    local map_file abs line
    have git || die "需要 git"
    [[ -d "$ADD_LOCAL" ]] || die "本地路径不存在: $ADD_LOCAL"
    is_repo "$ADD_LOCAL" || die "不是 git 仓库: $ADD_LOCAL"
    abs="$(abs_path "$ADD_LOCAL")"
    map_file="${MAP_FILE:-$DEFAULT_MAP}"
    line="${abs}|${ADD_URL}"
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将加入映射文件 $map_file: $line"
        do_apply
        return 0
    fi
    mkdir -p "$(dirname "$map_file")"
    if [[ -f "$map_file" ]] && grep -qxF "$line" "$map_file"; then
        info "映射已存在: $map_file"
    else
        printf '%s\n' "$line" >> "$map_file"
        ok "已加入映射文件 $map_file"
    fi
    do_apply
}

do_check() {
    local tmp_map line local_path url acados_path desc proto
    local missing=0
    have git || die "需要 git"

    tmp_map="$(mktemp)"
    trap "rm -f '$tmp_map'" EXIT
    collect_mappings > "$tmp_map"

    info "检查本地镜像 ..."
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ -z "$line" || "$line" != *"|"* ]]; then
            continue
        fi
        local_path="${line%%|*}"
        url="${line#*|}"
        if [[ -d "$local_path" ]] && is_repo "$local_path"; then
            ok "$url -> $local_path"
        else
            warn "缺失: $url -> $local_path"
            missing=$((missing + 1))
        fi
    done < "$tmp_map"
    rm -f "$tmp_map"
    trap - EXIT

    if acados_path="$(find_repo acados)"; then
        if git -C "$acados_path" show-ref --verify --quiet "refs/heads/$ACADOS_REF" \
            || git -C "$acados_path" show-ref --verify --quiet "refs/tags/$ACADOS_REF"; then
            ok "acados 包含 $ACADOS_REF"
        else
            warn "acados 缺少 $ACADOS_REF；请确认网络好的机器上 clone 的分支/标签"
        fi
    else
        warn "缺少 acados 本地镜像"
    fi

    if [[ -x /opt/acados/bin/t_renderer ]]; then
        if have file; then
            desc="$(file -b /opt/acados/bin/t_renderer 2>/dev/null || true)"
            ok "已存在 /opt/acados/bin/t_renderer（$desc）"
        else
            ok "已存在 /opt/acados/bin/t_renderer"
        fi
    else
        warn "缺少 /opt/acados/bin/t_renderer；playbook 会尝试直连 GitHub 下载"
        info "在网络好的机器上下载 t_renderer-${ACADOS_TERA_VERSION}-linux-arm64，再用 install_tera_renderer.sh --from-file 安装"
    fi

    proto="$(git config --system --get protocol.file.allow 2>/dev/null || true)"
    if [[ "$proto" == "always" ]]; then
        ok "protocol.file.allow=always"
    else
        warn "protocol.file.allow 不是 always；本地路径子模块会报 transport 'file' not allowed"
        info "修复：重新运行 apply，或 sudo git config --system protocol.file.allow always"
    fi

    if [[ $missing -gt 0 ]]; then
        warn "共有 $missing 个映射缺少本地仓库；apply 会跳过它们"
        return 1
    fi
    info "检查完成"
}

do_list() {
    display_url_rewrites
    if [[ -f "$STATE_FILE" ]]; then
        info "本脚本记录的映射（$STATE_FILE）："
        sed 's/^/  /' "$STATE_FILE"
    else
        info "本脚本没有记录（$STATE_FILE 不存在）"
    fi
}

revert_protocol_file_allow() {
    [[ -f "${CONFIG_DIR}/protocol.file.allow.set" ]] || return 0
    if [[ $DRY_RUN -eq 1 ]]; then
        info "[dry-run] 将撤销 protocol.file.allow"
        return 0
    fi
    need_sudo
    "${SUDO[@]}" git config --system --unset-all protocol.file.allow 2>/dev/null || true
    rm -f "${CONFIG_DIR}/protocol.file.allow.set"
    ok "已撤销 protocol.file.allow"
}

do_undo() {
    local line local_path url removed=0
    have git || die "需要 git"
    revert_protocol_file_allow
    if [[ ! -f "$STATE_FILE" ]]; then
        warn "没有找到本脚本记录: $STATE_FILE"
        display_url_rewrites
        return 0
    fi
    if [[ $DRY_RUN -eq 0 ]]; then
        need_sudo
    fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        if [[ -z "$line" || "$line" != *"|"* ]]; then
            continue
        fi
        local_path="${line%%|*}"
        url="${line#*|}"
        if [[ $DRY_RUN -eq 1 ]]; then
            info "[dry-run] git config --system --unset-all url.${local_path}.insteadOf"
            info "[dry-run] git config --system --fixed-value --unset-all safe.directory ${local_path}"
        else
            if "${SUDO[@]}" git config --system --unset-all "url.${local_path}.insteadOf" 2>/dev/null; then
                ok "已撤销: $url -> $local_path"
                removed=$((removed + 1))
            else
                warn "系统配置中没有找到: url.${local_path}.insteadOf"
            fi
            "${SUDO[@]}" git config --system --fixed-value --unset-all safe.directory "$local_path" 2>/dev/null || true
        fi
    done < "$STATE_FILE"
    if [[ $DRY_RUN -eq 0 ]]; then
        rm -f "$STATE_FILE"
    fi
    info "撤销完成（$removed 条）"
}

do_clone_commands() {
    local entry name url acados_path gm
    declare -A seen=()
    cat <<EOF
在网络好的电脑上执行（然后把 $ROOT 整个目录拷到本机同一路径）：

  mkdir -p "$ROOT" && cd "$ROOT"
EOF
    for entry in "${BUILTIN_REPOS[@]}"; do
        name="${entry%%|*}"
        url="${entry#*|}"
        seen[$url]=1
        printf '  git clone --mirror %s %s.git\n' "$url" "$name"
    done
    if acados_path="$(find_repo acados)" \
        && gm="$(git -C "$acados_path" show "${ACADOS_REF}:.gitmodules" 2>/dev/null)"; then
        while IFS= read -r url; do
            [[ "$url" == https://github.com/* ]] || continue
            if [[ -n "${seen[$url]:-}" ]]; then
                continue
            fi
            seen[$url]=1
            name="${url##*/}"
            name="${name%.git}"
            printf '  git clone --mirror %s %s.git\n' "$url" "$name"
        done < <(printf '%s\n' "$gm" | sed -n 's/^[[:space:]]*url = //p')
    else
        info "本机还没有 acados 镜像，无法从 .gitmodules 补充子模块；先 clone acados 后重跑 clone-commands" >&2
    fi
    cat <<EOF

以上列表包含内置仓库和 acados v${ACADOS_REF#v} 的 .gitmodules 子模块；
test_data 可能较大，--mirror 只拉 git 对象，LFS 数据按需处理。

tera renderer 是 release 二进制，不走 git，需要单独下载：

  curl -fLO "https://github.com/acados/tera_renderer/releases/download/${ACADOS_TERA_VERSION}/t_renderer-${ACADOS_TERA_VERSION}-linux-arm64"

拷到目标机后，用安装脚本（推荐）：

  ./cn_tools/install_tera_renderer.sh --from-file ./t_renderer-${ACADOS_TERA_VERSION}-linux-arm64

也可以手动：

  sudo install -d -m 0755 /opt/acados/bin
  sudo install -m 0755 t_renderer-${ACADOS_TERA_VERSION}-linux-arm64 /opt/acados/bin/t_renderer

目标机上：

  ./git_insteadof_cn.bash check
  ./git_insteadof_cn.bash apply
EOF
}

case "$COMMAND" in
    apply)          do_apply ;;
    add)            do_add ;;
    check)          do_check ;;
    list)           do_list ;;
    undo)           do_undo ;;
    clone-commands) do_clone_commands ;;
esac
