# openscenario_interpreter 构建时 boostorg/json 拉取失败（离线处理）

适用环境：Ubuntu 22.04 + ROS 2 Humble + Autoware 2.0.0，
`scenario_simulator` 仓库，GitHub 直连不可用或极不稳定。

## 现象

`colcon build` 时 `openscenario_interpreter` 在配置阶段失败：

```text
Cloning into 'boost_json-src'...
fatal: unable to access 'https://github.com/boostorg/json.git/':
Failed to connect to github.com port 443 after 129824 ms: Connection timed out
...
CMake Error at boost_json-subbuild/.../boost_json-populate-gitclone.cmake:31 (message):
  Failed to clone repository: 'https://github.com/boostorg/json.git'
```

随后依赖它的包被 aborted。

## 原因

`openscenario_interpreter` 的 CMake 用 `FetchContent` 在构建时拉取 Boost.JSON：

```cmake
FetchContent_Declare(
  boost_json
  GIT_REPOSITORY https://github.com/boostorg/json.git
  GIT_TAG boost-1.77.0)
```

源码位置：
`src/simulator/scenario_simulator/openscenario/openscenario_interpreter/CMakeLists.txt`

GitHub 不通时，FetchContent 的 `git clone` 会失败；失败状态会缓存在
`build/openscenario_interpreter` 里，重试前最好清掉。

## 方案 A：本地 mirror + insteadOf（推荐）

与你之前给 acados 做离线镜像的方式一致，构建时 CMake 仍写 GitHub URL，
由系统级 `url.<本地路径>.insteadOf` 改写到本地。

### 1. 网络好的机器

```bash
git clone --mirror https://github.com/boostorg/json.git ~/src/boost_json.git
```

把 `boost_json.git` 整个目录拷到目标机的 `~/src/boost_json.git`。

`--mirror` 会保留所有 refs/tags，包括 CMake 需要的 `boost-1.77.0`。

### 2. 目标机添加映射

```bash
cd ~/autoware-2.0.0

./src/cn_tools/git_insteadof_cn.bash add \
  ~/src/boost_json.git https://github.com/boostorg/json.git

# 检查
./src/cn_tools/git_insteadof_cn.bash check
```

验证改写已经生效（应该完全不访问 GitHub）：

```bash
git ls-remote https://github.com/boostorg/json.git refs/tags/boost-1.77.0
# 期望输出：<hash> refs/tags/boost-1.77.0
```

### 3. 清理失败的 FetchContent 缓存并重建

```bash
cd ~/autoware-2.0.0
rm -rf build/openscenario_interpreter

source /opt/ros/humble/setup.bash
colcon build --packages-select openscenario_interpreter --symlink-install

# 通过后再全量构建，之前 aborted 的包会重新编译
colcon build --symlink-install
```

`build/openscenario_interpreter` 里保存了上次失败的 FetchContent 下载缓存，
不清理可能继续复用半成品。

## 方案 B：FETCHCONTENT_SOURCE_DIR_BOOST_JSON

不想修改系统 git 配置时，直接把源码目录喂给 FetchContent。

### 1. 网络好的机器

```bash
git clone --branch boost-1.77.0 \
  https://github.com/boostorg/json.git boost_json_src
```

把 `boost_json_src` 拷到目标机的 `~/boost_json_src`（路径随意）。

### 2. 目标机构建

```bash
cd ~/autoware-2.0.0
rm -rf build/openscenario_interpreter

source /opt/ros/humble/setup.bash
colcon build --packages-select openscenario_interpreter --symlink-install \
  --cmake-args -DFETCHCONTENT_SOURCE_DIR_BOOST_JSON=$HOME/boost_json_src

# 全量构建时也带上这个参数，避免重新配置时又联网
colcon build --symlink-install \
  --cmake-args -DFETCHCONTENT_SOURCE_DIR_BOOST_JSON=$HOME/boost_json_src
```

变量名来自 FetchContent 的名字 `boost_json`，即
`FETCHCONTENT_SOURCE_DIR_BOOST_JSON`。其它包会忽略这个未使用的变量。

## 说明

- 本问题与 CUDA 12.6、`cuda_blackboard` 无关，纯属构建期 GitHub 访问失败。
- `embree_vendor`、`glog`、`nebula` 等 aborted 包会随全量构建重新编译；
  `embree_vendor` 如果也 clone GitHub 上的 embree，现有
  `url./home/promote/src/embree.git.insteadOf https://github.com/embree/embree.git`
  映射应该能覆盖。
- 其它 `FetchContent` 的 GitHub 依赖可以同样处理：
  ```bash
  ./src/cn_tools/git_insteadof_cn.bash add \
    ~/src/<name>.git https://github.com/<org>/<repo>.git
  ```
  URL 从对应包的 `CMakeLists.txt` 里查。
- 本地方案依赖 `~/src/boost_json.git` 一直存在；如果删除，构建会重新访问 GitHub。
- `git_insteadof_cn.bash add` 会写系统级 `/etc/gitconfig`，并设置
  `protocol.file.allow=always` 与 `safe.directory`；`undo` 可撤销。
- 如果以后重新 `vcs import` 或重克隆 `scenario_simulator`，系统 git 改写仍然有效，
  不需要重新配置（只要本地 mirror 还在）。
