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
| `install_egm2008.sh` | 预装 GeographicLib EGM2008 大地水准面数据，跳过 SourceForge 下载 | 是（写 `/usr/share/GeographicLib`） | `--proxy URL` / `--no-proxy` |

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

## install_egm2008.sh

```bash
./cn_tools/install_egm2008.sh --help
./cn_tools/install_egm2008.sh               # 已安装则跳过
./cn_tools/install_egm2008.sh --force       # 强制重装
```
