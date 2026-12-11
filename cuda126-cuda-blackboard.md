# CUDA 12.6 下 cuda_blackboard 编译失败

适用环境：Jetson Orin / JetPack 6.2、Ubuntu 22.04、CUDA 12.6.11、Autoware 2.0.0、
`cuda_blackboard` 0.4.0。

## 现象

`colcon build` 时 `cuda_blackboard` 报：

```text
.../cuda_mem_pool_context.cpp:42:36: error:
'cudaStreamGetDevice' was not declared in this scope; did you mean 'cudaStreamGetId'?
```

随后依赖它的包（`autoware_image_transport_decompressor` 等）被 aborted。

## 原因

- 本机 `/usr/local/cuda` 指向 **CUDA 12.6.11**：

```bash
cat /usr/local/cuda/version.json | grep -m1 '"version"'
```

- `cuda_blackboard` 0.4.0 的 `src/cuda_mem_pool_context.cpp` 调用了
  `cudaStreamGetDevice`，这个 API 不存在于 CUDA 12.6 的头文件里；
  编译器提示的 `cudaStreamGetId` 是另一个 API（返回 stream ID，不是 device），不能替代。
- Autoware 2.0.0 的 dev_env 期望更新的 CUDA，但 JetPack 6.2 自带 12.6，
  在 Jetson 上升级 CUDA 的风险较高。

## 解决方案：应用本地补丁（推荐）

补丁文件：`src/cn_tools/patches/cuda_blackboard-cuda126.patch`

它把：

```cpp
CUDA_BLACKBOARD_CHECK_CUDA_ERROR(cudaStreamGetDevice(stream_, &device_id));
```

替换为：

```cpp
CUDA_BLACKBOARD_CHECK_CUDA_ERROR(cudaGetDevice(&device_id));
```

`stream_` 和 `free_stream_` 就是在同一个构造函数里、当前 device 上刚创建的，
中间没有切换 device，所以这里 `cudaGetDevice` 与 `cudaStreamGetDevice` 等价。

应用：

```bash
cd ~/autoware-2.0.0/src/universe/external/cuda_blackboard
git apply ~/autoware-2.0.0/src/cn_tools/patches/cuda_blackboard-cuda126.patch

# 确认改动
git diff -- src/cuda_mem_pool_context.cpp
```

补丁已经应用过时，再执行 `git apply` 会报 `patch does not apply`，这是正常的。
用下面的命令确认：

```bash
# 已应用：输出为空、退出码 0
git apply --reverse --check \
  ~/autoware-2.0.0/src/cn_tools/patches/cuda_blackboard-cuda126.patch
```

需要从干净状态重新打补丁时：

```bash
cd ~/autoware-2.0.0/src/universe/external/cuda_blackboard
git checkout -- src/cuda_mem_pool_context.cpp
git apply ~/autoware-2.0.0/src/cn_tools/patches/cuda_blackboard-cuda126.patch
```

## 重建

```bash
cd ~/autoware-2.0.0
source /opt/ros/humble/setup.bash

# 先单独确认 cuda_blackboard
colcon build --packages-select cuda_blackboard --symlink-install

# 通过后再全量，之前 aborted 的包会重新编译
colcon build --symlink-install
```

## 备选方案：升级 CUDA

如果希望不修改源码，可以安装 CUDA 12.8+，把 `/usr/local/cuda`/PATH 指过去，
然后撤销补丁：

```bash
cd ~/autoware-2.0.0/src/universe/external/cuda_blackboard
git checkout -- src/cuda_mem_pool_context.cpp
```

但在 JetPack 6.2 上升级 CUDA 可能影响 JetPack 自带的 CUDA/TensorRT 组合，
风险高于本地补丁；仅在确认版本兼容性时使用。

## 注意

- 补丁是本地修改；以后执行 `vcs import` 或 `git checkout` 重置了
  `cuda_blackboard` 后，需要重新 `git apply`。
- 不要重复应用补丁；先用 `--reverse --check` 判断当前状态。
- 如果未来升级到包含 `cudaStreamGetDevice` 的 CUDA，可以撤销补丁恢复上游代码。
