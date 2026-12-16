# cn_tools — 国内网络环境工具与补丁

本目录集中存放国内网络环境专用的工具脚本与补丁，用于绕开或加速被墙、较慢的海外下载源。
仅本机使用：**未纳入 git**，升级或重新克隆 Autoware 时请自行备份。

## 约定

- 网络适配脚本命名：`*_cn.bash`。
- 补丁统一放 `patches/` 目录，文件名以 `.patch` 结尾；不直接修改 Autoware 上游源码。
- 每个脚本必须支持 `--help`。
- 需要 sudo 的脚本在下方索引表中标注。

## 脚本索引

| 脚本 | 用途 | 需要 sudo | 代理 |
|---|---|---|---|
| `rosdep_update_cn.bash` | 用 TUNA/USTC 镜像初始化并更新 rosdep，绕开 GitHub raw | 是（写 `/etc/ros/rosdep`） | 默认继承环境变量，`--no-proxy` 关闭 |
| `fix-python-yamale.sh` | 为 rosdep 注册 `python-yamale-pip` 本地规则（pip 安装 yamale），解决 `Cannot locate rosdep definition` | 是（写 `/etc/ros/rosdep`） | 不涉及 |
| `install_egm2008.sh` | 预装 GeographicLib EGM2008 大地水准面数据，跳过 SourceForge 下载 | 是（写 `/usr/share/GeographicLib`） | `--proxy URL` / `--no-proxy` |
| `install_tera_renderer.sh` | 安装 acados tera renderer（t_renderer）到 `/opt/acados/bin/t_renderer`；支持国内加速前缀、`--from-file` 离线安装和 `--sha256` 校验 | 是（写 `/opt/acados/bin`） | `--proxy URL` / `--no-proxy` |
| `prepare_dev_env_cn.bash` | `install_dev_env` 安装前初始化与排雷：root/全局 pip 镜像、ansible/collection 校验、Jetson/ROS/apt/gpg/连通性检查，并输出推荐命令 | 是（写 `/etc/pip.conf`、`/root/.config/pip`；`--fix` 会改 gpg 属主、停用冲突的 `ros2.list`；`--github-mirror` 会写 `/etc/gitconfig`） | 默认继承环境变量，`--proxy URL` / `--no-proxy` |
| `git_insteadof_cn.bash` | 离线 GitHub：用 `url.<本地路径>.insteadOf` 把仓库指向从网络好的机器拷来的 `git clone --mirror`；支持 apply/add/check/list/undo/clone-commands | 是（写 `/etc/gitconfig`） | 不涉及 |

## rosdep_update_cn.bash

```bash
./cn_tools/rosdep_update_cn.bash            # 默认 TUNA，失败自动切 USTC
./cn_tools/rosdep_update_cn.bash --mirror ustc
./cn_tools/rosdep_update_cn.bash --no-proxy # 环境里有失效代理时
./cn_tools/rosdep_update_cn.bash --print    # 只打印将写入的 sources 列表
```

若以后手动执行 `rosdep update` 也想走镜像，把下面一行加入 `~/.bashrc`：

```bash
echo 'export ROSDISTRO_INDEX_URL=https://mirrors.tuna.tsinghua.edu.cn/rosdistro/index-v4.yaml' >> ~/.bashrc
```

## fix-python-yamale.sh

```bash
./cn_tools/fix-python-yamale.sh --help
./cn_tools/fix-python-yamale.sh
```

- 向 `/etc/ros/rosdep/local.d/autoware-extra.yaml` 写入带 OS 层（ubuntu/debian）的 pip 规则，并在 `/etc/ros/rosdep/sources.list.d/50-autoware-local.list` 注册该本地源；重复执行幂等。
- 本地源独立于 `20-default.list`，重跑 `rosdep_update_cn.bash` 后仍有效。
- 国内网络更新缓存用 `rosdepc update`（未安装时先 `sudo pip3 install rosdepc`），海外网络用 `rosdep update`。

## install_egm2008.sh

```bash
./cn_tools/install_egm2008.sh --help
./cn_tools/install_egm2008.sh               # 已安装则跳过
./cn_tools/install_egm2008.sh --force       # 强制重装
./cn_tools/install_egm2008.sh --no-proxy    # 环境里有失效代理时
./cn_tools/install_egm2008.sh --from-file ./egm2008-1.tar.bz2   # 离线安装（也支持 .zip）
```

- `--no-proxy` 会同时清掉 aria2c 读取的代理环境变量，避免继续走失效代理。
- 离线：在网络好的机器下载 `egm2008-1.tar.bz2`（或包含 `geoids/egm2008-1.pgm` 的 `.zip`），拷到本机后用 `--from-file` 安装。

## install_tera_renderer.sh

安装 acados 的 tera renderer 二进制，默认 `/opt/acados/bin/t_renderer`：

```bash
./cn_tools/install_tera_renderer.sh --help
./cn_tools/install_tera_renderer.sh                 # 自动 arm64/amd64，尝试加速前缀
./cn_tools/install_tera_renderer.sh --from-file ~/t_renderer-v0.2.0-linux-arm64
./cn_tools/install_tera_renderer.sh --proxy http://192.168.22.86:7897
./cn_tools/install_tera_renderer.sh --no-proxy
```

- 默认版本 `v0.2.0`；已存在且是当前架构的有效 ELF 会跳过，`--force` 强制重装。
- 加速前缀都不可用时，在网络好的机器下载 `t_renderer-v0.2.0-linux-arm64`，再用 `--from-file` 安装。
- acados 角色的 `get_url` 默认 `force: no`，检测到该文件存在会跳过下载。

## prepare_dev_env_cn.bash

在运行 `ansible-playbook autoware.dev_env.install_dev_env` 之前执行，完成国内网络初始化并提前排掉已知阻断项：

```bash
./cn_tools/prepare_dev_env_cn.bash --help
./cn_tools/prepare_dev_env_cn.bash              # 初始化 pip 镜像、刷新 collection、跑检查
./cn_tools/prepare_dev_env_cn.bash --fix        # 额外修复 ~/.gnupg 属主、ros2.list/.sources 冲突
./cn_tools/prepare_dev_env_cn.bash --dry-run    # 只检查，不写配置、不安装
./cn_tools/prepare_dev_env_cn.bash --proxy http://192.168.22.86:7897
./cn_tools/prepare_dev_env_cn.bash --github-mirror auto
./cn_tools/prepare_dev_env_cn.bash --undo-github-mirror
```

它主要做这几件事：

- 给 `/etc/pip.conf` 和 `/root/.config/pip/pip.conf` 写入国内 pip 镜像（TUNA → USTC → 阿里云自动选择）。Ansible 的 become 任务以 root（`HOME=/root`）运行 pip，读不到普通用户的 `~/.pip/pip.conf`，这是 `scipy (from versions: none)` 的根因。
- 确认 ansible 10.x 可用，并执行 `ansible-galaxy collection install -f -r ansible-galaxy-requirements.yaml`。
- 检查并给出 skip-tags 建议：Jetson 跳 `nvidia`、已装 ROS 跳 `ros2`、大模型下载 `artifacts` 单独执行；若 Launchpad/keyserver 不可达，会建议再跳 `agnocast`。
- 检查 `~/.gnupg` 属主、`ros2.list`/`ros2.sources` 的 Signed-By 冲突（`--fix` 修复）。
- 检查 GitHub、packages.ros.org、api.github.com 等关键源的连通性。
- GitHub 直连不可用时，`--github-mirror auto` 会探测国内镜像，写入系统 git 的 `url.<镜像>.insteadOf`（Ansible 的 root 任务同样生效），并预下载 `/opt/acados/bin/t_renderer`；安装完成后用 `--undo-github-mirror` 撤销。
- 如果 GitHub 直连和 `--github-mirror` 的候选镜像都不可用，改用 `git_insteadof_cn.bash` 的离线镜像方案。
- 最后打印推荐的 `ansible-playbook ... --skip-tags ... --ask-become-pass` 命令。

注意：第三方 GitHub 镜像有可用性和供应链风险；`--github-mirror` 的改写是系统级配置，脚本会把选中的镜像记录在 `~/.config/cn_tools/github_mirror`，安装完成后可撤销。

注意：`--skip-tags nvidia` 会连带跳过 spconv；需要时单独补装：

```bash
ansible-playbook autoware.dev_env.install_dev_env \
  --tags spconv -e spconv_is_jetson=true --ask-become-pass
```

脚本不会运行 playbook 本身。

## git_insteadof_cn.bash

当 GitHub 直连和国内镜像都不可用时，用网络好的电脑做离线镜像，再通过系统级 git 改写让 Ansible 的 root git 任务使用本地仓库。

```bash
# 网络好的电脑：打印需要执行的 clone --mirror 命令
./cn_tools/git_insteadof_cn.bash clone-commands
# 按输出执行后，把 ~/src 整个目录拷到目标机同一路径

# 目标机
./cn_tools/git_insteadof_cn.bash check
./cn_tools/git_insteadof_cn.bash apply
./cn_tools/git_insteadof_cn.bash list
./cn_tools/git_insteadof_cn.bash undo
```

追加自定义映射（例如 embree）：

```bash
./cn_tools/git_insteadof_cn.bash add \
  /home/promote/src/embree https://github.com/embree/embree.git
```

- 默认根目录 `~/src`，本地仓库可以是 `~/src/acados` 或 `~/src/acados.git`。
- 写系统级 `/etc/gitconfig`（Ansible 的 root git 任务生效），首次修改会备份为 `/etc/gitconfig.bak.cn_tools`。
- `--mirror` 会保留所有 refs；acados 的子模块（blasfeo/hpipm/qpoases、Clarabel.cpp、test_data 等）也要各自 clone，否则 submodule update 仍会找网络。`clone-commands` 会从 acados 的 `.gitmodules` 自动补全这个列表。
- 本地路径子模块需要 `protocol.file.allow=always`（Git ≥2.38 默认禁止子模块使用 `file` 传输）；`apply` 会设置，`undo` 会在本脚本设置过时撤销。
- `tera renderer` 是 release 二进制，不走 git，需要单独下载并安装到 `/opt/acados/bin/t_renderer`（`clone-commands` 里有命令）。

## 问题解决记录

| 文档 | 内容 |
|---|---|
| `rosdep-pacmod3-yamale.md` | rosdep 无法解析 `pacmod3_msgs` / `python-yamale-pip` 的原因与处理 |
| `cuda126-cuda-blackboard.md` | CUDA 12.6 下 `cuda_blackboard` 编译失败（`cudaStreamGetDevice`）的原因、补丁与重建步骤 |
| `openscenario-boost-json-offline.md` | `openscenario_interpreter` 构建时 FetchContent 拉取 boostorg/json 失败的离线处理 |

## patches/

| 补丁 | 用途 |
|---|---|
| `cuda_blackboard-cuda126.patch` | 让 `cuda_blackboard` 0.4.0 在 CUDA 12.6 上编译：`cudaStreamGetDevice` 在 12.6 不存在，改用 `cudaGetDevice` |
| `autoware_tensorrt_plugins-no-spconv.patch` | 无 spconv 时让 `autoware_tensorrt_plugins` 仍调用 `ament_auto_package()`，生成 `local_setup.bash`，避免 `source install/setup.bash` 失败 |
