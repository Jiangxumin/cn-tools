# rosdep 报错：pacmod3_msgs 与 python-yamale-pip

适用环境：Ubuntu 22.04 + ROS 2 Humble + Autoware 2.0.0，rosdep 源使用 TUNA 镜像。

## 现象

`rosdep update` 正常，但：

```bash
rosdep install -y --from-paths src --ignore-src --rosdistro humble
```

报：

```text
ERROR: the following packages/stacks could not have their rosdep keys resolved
to system dependencies:
pacmod_interface: Cannot locate rosdep definition for [pacmod3_msgs]
scenario_test_runner: Cannot locate rosdep definition for [python-yamale-pip]
```

这两个问题的性质不同，不是换镜像或加代理能解决的。

## 1. python-yamale-pip

### 原因

`python-yamale-pip` 是 ROS 包声明的 rosdep key，但当前 rosdep 索引（TUNA 镜像的
`python.yaml`）里没有这个定义，所以 rosdep 无法把它映射成 `pip install yamale`。

先确认镜像里是否真的缺失：

```bash
curl -s https://mirrors.tuna.tsinghua.edu.cn/rosdistro/rosdep/python.yaml \
  | grep -n -A5 yamale
```

没有输出就说明缺失。

### 方案 A：pip 安装 + rosdep 跳过（推荐）

```bash
python3 -m pip install --user yamale

cd ~/autoware-2.0.0
rosdep install -y --from-paths src --ignore-src --rosdistro "$ROS_DISTRO" \
  --skip-keys "python-yamale-pip"
```

### 方案 B：加本地 rosdep 定义（让 rosdep 自动安装）

```bash
sudo tee /etc/ros/rosdep/local.yaml >/dev/null <<'EOF'
python-yamale-pip:
  ubuntu:
    pip:
      packages: [yamale]
EOF

echo 'yaml file:///etc/ros/rosdep/local.yaml' | \
  sudo tee -a /etc/ros/rosdep/sources.list.d/20-default.list

rosdep update
```

注意：`src/cn_tools/rosdep_update_cn.bash` 会重写 `20-default.list`，
以后重跑它之后要把 `local.yaml` 这一行再补回去。

## 2. pacmod3_msgs

### 原因

`pacmod3_msgs` 是 AutonomouStuff 的 ROS 消息包（源码包），不是系统 rosdep 依赖。
Autoware 的 `pacmod_interface` 依赖它，但它没有被包含在当前
`repositories/*.repos` 里，所以 `src` 中找不到；`rosdep --ignore-src`
无从忽略，只能报 “Cannot locate rosdep definition”。

### 方案 A：把源码包放进工作区（推荐）

```bash
cd ~/autoware-2.0.0/src
git clone https://github.com/astuff/pacmod3_msgs.git vehicle/pacmod3_msgs
```

GitHub 不通时走离线镜像：

```bash
# 网络好的机器
git clone --mirror https://github.com/astuff/pacmod3_msgs.git \
  ~/src/pacmod3_msgs.git

# 拷贝到 Jetson 后
./src/cn_tools/git_insteadof_cn.bash add \
  ~/src/pacmod3_msgs.git https://github.com/astuff/pacmod3_msgs.git

# Jetson 上 clone（会被 insteadOf 改写成本地镜像）
git clone https://github.com/astuff/pacmod3_msgs.git \
  ~/autoware-2.0.0/src/vehicle/pacmod3_msgs
```

也可以直接在网络好的机器上 `git clone` 普通仓库，然后把整个目录拷到
`~/autoware-2.0.0/src/vehicle/pacmod3_msgs`。

### 方案 B：暂时不使用 PACMod

```bash
find src -type d -name pacmod_interface
touch <找到的 pacmod_interface 目录>/COLCON_IGNORE
```

注意：ROS 2/colcon 使用的是 `COLCON_IGNORE`（或 `AMENT_IGNORE`），
不是 ROS 1 的 `CATKIN_IGNORE`。本机路径：

```text
src/vehicle/external/pacmod_interface/pacmod_interface/COLCON_IGNORE
```

已失败过的构建产物可以清掉：

```bash
rm -rf build/pacmod_interface install/pacmod_interface
```

然后 rosdep 跳过：

```bash
rosdep install -y --from-paths src --ignore-src --rosdistro "$ROS_DISTRO" \
  --skip-keys "pacmod3_msgs python-yamale-pip"
```

## 验证

```bash
cd ~/autoware-2.0.0

# pacmod3_msgs 是否在源码树里
find src -name package.xml -path '*pacmod3_msgs*'

# yamale 是否可导入
python3 -c 'import yamale; print(yamale.__file__)'

# 最终安装
rosdep install -y --from-paths src --ignore-src --rosdistro "$ROS_DISTRO" \
  --skip-keys "python-yamale-pip"
```

`pacmod3_msgs` 已经在 `src` 里时，rosdep 不会再报它；如果仍报，
把它也加进 `--skip-keys`，或检查它的 `package.xml` 中 `<name>` 是否确实是
`pacmod3_msgs`。

## 备注

- `python3 -m pip install --user yamale` 使用的是当前用户的 pip 镜像配置
  （`~/.pip/pip.conf`）；本机已配置阿里云镜像。
- 如果以后重新执行 `rosdep_update_cn.bash`，方案 B 中追加的 `local.yaml`
  需要重新加回 `20-default.list`。
- `pacmod3_msgs` 若用默认分支编译报 API 不兼容，可换一个与 Humble 匹配的
  tag/commit；它只是 `pacmod_interface` 的消息依赖，不影响其他模块。
