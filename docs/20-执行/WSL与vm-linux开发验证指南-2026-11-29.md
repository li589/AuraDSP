# WSL 与 vm-linux 开发验证指南（2026-11-29）

> 适用范围：AuraDSP 在 Windows 开发机上的 Linux 原生编译、CTest、SMOKE 与本地虚拟机联调。
> 本文只记录操作入口与环境约束，不替代 `docs/40-回顾/Linux真机验证清单.md` 的真机验收。

## 1. 选路原则

| 场景 | 优先通道 | 说明 |
|---|---|---|
| 本机快速验证 C/C++ 语法、对象链接和原生测试 | WSL | 直接访问 `/mnt/d/...` 工作树，无需同步源码 |
| 需要 CMake/Ninja/CTest 完整构建树 | 工具链齐全的 WSL，或 vm-linux | 当前开发机 WSL 没有 `cmake`/`ctest`，不要假设预设可直接运行 |
| 需要 Linux 桌面、GTK、PipeWire、真实音频设备 | vm-linux 或真 Linux 机器 | 无头原生测试不能替代桌面与声卡验收 |
| WSL 工具链缺失且 VM 不可达 | 记录环境阻塞 | 不静默安装系统包，不把 Windows 结果冒充 Linux 结果 |

当前环境快照（2026-11-29）：

- Windows：Git Bash，工作树 `D:\temp_desktop\Proj\JamesDSP`。
- WSL：Debian，GCC 14.2.0，`gcc`/`g++` 可用；`cmake`/`ctest` 不在 PATH。
- vm-linux：宿主机 `~/.ssh/config` 已配置别名 `vm-linux` → `192.168.204.130`，用户 `li`，现有主机密钥记录有效；2026-11-29 已恢复连通。
- VM 当前环境：Ubuntu 24.04.5 LTS、CMake/CTest 3.28.3、Ninja 1.11.1、GCC 13.3.0、Flutter 3.47.9 / Dart 3.13.7，8 核、约 6.2 GiB 内存。
- 上述 VM 状态每次使用前都要重新探测，不能把历史 IP 或历史连通结果当成当前事实。

## 2. WSL 使用

### 2.1 环境探测

在 Git Bash 中执行：

```bash
wsl -d Debian -- bash -lc '
  uname -a
  command -v gcc g++ cmake ctest ninja || true
  pwd
'
```

访问 Windows 工作树时，WSL 路径为：

```text
/mnt/d/temp_desktop/Proj/JamesDSP
```

Git Bash 可能把 `/mnt/d/...` 自动转换成 Windows 路径。直接调用 WSL 可执行文件时如遇到路径转换，可使用：

```bash
MSYS_NO_PATHCONV=1 wsl -d Debian -- bash -lc 'pwd'
```

较长脚本优先用 heredoc，避免多层引号与路径转换：

```bash
wsl -d Debian -- bash -s <<'EOF'
set -euo pipefail
ROOT=/mnt/d/temp_desktop/Proj/JamesDSP
cd "$ROOT"
git status --short
EOF
```

### 2.2 有 CMake/CTest 时的标准入口

工具链齐全时优先使用仓库预设，不手写第二套构建真相：

```bash
wsl -d Debian -- bash -s <<'EOF'
set -euo pipefail
ROOT=/mnt/d/temp_desktop/Proj/JamesDSP
cd "$ROOT"
cmake --preset linux-x64
cmake --build --preset linux-x64-release
ctest --test-dir build/linux/x64 -C Release --output-on-failure
EOF
```

也可以调用仓库脚本：

```bash
bash core/desktop/linux/build_engine.sh
```

该脚本内部执行 `linux-x64` 配置与 `linux-x64-release` 构建，产物约定为：

```text
core/desktop/linux/out/Release/libauradsp_engine.so
```

### 2.3 无 CMake/CTest 时的原生直编通道

直编只用于原生回归证据，不替代标准 CMake 产物。输出目录放在 git 忽略的 `build/linux/direct-*` 下，并遵循以下约束：

1. C 与 C++ 必须使用同一份当前头文件；头文件或结构布局变化后使用全新输出目录，不能复用旧对象。
2. legacy C 源排除重复的 `eel2/cpthread.c` 和桌面不需要的 `legacy/jamesdsp.c`。
3. GCC 14 下按 `core/desktop/linux/CMakeLists.txt` 的既有口径恢复五条 legacy 诊断：
   - `-Wno-error=incompatible-pointer-types`
   - `-Wno-error=implicit-function-declaration`
   - `-Wno-error=int-conversion`
   - `-Wno-error=implicit-int`
   - `-Wno-error=return-mismatch`
4. C 使用 `-std=gnu11 -include stdint.h`；C++ 使用 `-std=c++20 -include engine/auradsp_gcc_shim.h`。
5. 无插件裁剪口径使用 `-DAURADSP_NO_PLUGINS=1`，并与测试目标保持一致。

源清单与对象清单可生成到直编目录，便于审计：

```bash
wsl -d Debian -- bash -s <<'EOF'
set -euo pipefail
ROOT=/mnt/d/temp_desktop/Proj/JamesDSP
OUT="$ROOT/build/linux/direct-check"
mkdir -p "$OUT/obj"
find "$ROOT/engine/legacy" -type f -name '*.c' \
  ! -path '*/eel2/cpthread.c' ! -path '*/legacy/jamesdsp.c' \
  | sort > "$OUT/sources.txt"
wc -l "$OUT/sources.txt"
EOF
```

编译时必须带上仓库的 include 路径，至少覆盖：

```text
engine
engine/chain
engine/plugins/api
engine/plugins/driver
engine/plugins/platform/posix
engine/legacy
engine/legacy/jdsp
vendor/plugin-api
```

常见原生回归入口：

```bash
# legacy 并发与生命周期
legacy_mutex_test recursive
legacy_mutex_test sample_rate
legacy_mutex_test block_swap
legacy_mutex_test rate_swap

# EQ 刷新
multimodal_eq_concurrency_test frozen
multimodal_eq_concurrency_test race

# 拓扑与几何
probe_topology_test
geometry_atomic_test

# DSP boundary
dsp_boundary_test liveprog
dsp_boundary_test reverb
dsp_boundary_test multimodal_eq
dsp_boundary_test pool_first_block
dsp_boundary_test limiter_deque
dsp_boundary_test gate_envelope
dsp_boundary_test harmonic_alignment
dsp_boundary_test tube_dc
dsp_boundary_test loudness_state
dsp_boundary_test spatial_geometry
dsp_boundary_test reverb_state
dsp_boundary_test compressor
dsp_boundary_test compressor_commit_retry
```

`geometry_atomic_test` 在 Linux 通过 `dlsym(RTLD_DEFAULT, ...)` 解析引擎 ABI；直编可执行文件需导出相应符号（例如链接时使用 `-rdynamic`），否则会把链接/导出问题误报成几何行为失败。

## 3. vm-linux 使用

### 3.1 连接前探测

优先使用 SSH 别名：

```bash
ssh -o BatchMode=yes -o ConnectTimeout=10 vm-linux '
  uname -a
  command -v cmake ctest ninja g++ flutter || true
  pwd
'
```

如果别名不存在，先确认虚拟机已开机、NAT 网卡正常、当前 IP 未变化。当前已配置的宿主机用户级 `~/.ssh/config` 为：

```ssh-config
Host vm-linux
    HostName 192.168.204.130
    User li
    IdentityFile ~/.ssh/id_ed25519
```

密钥认证已可免密登录；`sudo` 密码只用于交互式提权，不写入 SSH 配置。若 VM 迁移导致 IP 变化，先探测再更新别名，不要盲目删除 known_hosts。

### 3.2 源码同步

优先在 VM 仓库内通过 git 更新到待验证提交，避免手抄文件清单：

```bash
ssh vm-linux '
  cd /home/li/Workspace/AuraDSP
  git status --short
  git fetch --all
  git checkout <待验证分支或提交>
'
```

执行前确认 VM 工作树没有需要保留的未提交修改。不要用 `git reset --hard` 或 `git clean` 覆盖未知工作。

本地提交尚未 push、但 VM 已包含共同祖先时，可用临时 git bundle 快进，避免改远端或手抄文件清单：

```bash
# Windows 开发机：VM 当前提交为 82791689，本地待验证头为 feature/linux
git bundle create /tmp/jamesdsp-feature-linux.bundle 82791689..feature/linux
scp /tmp/jamesdsp-feature-linux.bundle vm-linux:/tmp/

# VM：工作树必须干净
ssh vm-linux '
  set -e
  cd /home/li/Workspace/AuraDSP
  test -z "$(git status --porcelain)"
  git fetch /tmp/jamesdsp-feature-linux.bundle feature/linux
  git merge --ff-only FETCH_HEAD
  rm -f /tmp/jamesdsp-feature-linux.bundle
'
```

Git Bash 中可用 Windows 临时目录替代 `/tmp`，但远端清理路径要与实际 scp 目标一致。

### 3.3 标准构建与测试

```bash
ssh vm-linux '
  set -e
  cd /home/li/Workspace/AuraDSP
  cmake --preset linux-x64
  cmake --build --preset linux-x64-release
  ctest --test-dir build/linux/x64 -C Release --output-on-failure
'
```

Flutter Linux 构建：

```bash
ssh vm-linux '
  set -e
  cd /home/li/Workspace/AuraDSP/app/auradsp_app
  flutter build linux --release --no-tree-shake-icons
'
```

`--no-tree-shake-icons` 是仓库既有硬性要求，不可省略。

### 3.4 凭证与权限

- SSH 优先使用密钥；密码只通过交互式登录或宿主机安全凭据机制输入。
- `sudo` 密码不得写入文档、脚本、命令行历史、Git 仓库或 CI 日志。
- 不为了测试修改 `known_hosts`、系统信任存储或用户凭证。
- 系统包安装、内核模块加载、驱动安装等动作必须单独确认；本文不授予自动执行权限。

## 4. 常见问题

| 症状 | 处理 |
|---|---|
| `cmake: command not found` | 使用工具链齐全的 VM，或走 WSL 直编；不要用 Windows CMake 冒充 Linux 构建 |
| VM `Connection timed out` | 检查电源、NAT、当前 IP 和 SSH 服务；不要盲目删除 known_hosts |
| `/mnt/d/...` 被 Git Bash 改写 | 使用 heredoc 或 `MSYS_NO_PATHCONV=1` |
| 同一测试在 WSL 崩溃、Windows 通过 | 先核对结构体布局、编译定义、对象新鲜度和链接方式；用基线归档做同口径对照 |
| 修改头文件后结果异常 | 使用全新 `direct-*` 目录重编，排除旧对象混用 |
| Flutter 测试 `did not complete` | 先隔离到单文件/单用例重跑；区分加载器中断与真实断言失败，不删测试绕过 |
| 无头 VM 测试通过 | 只能说明原生/协议层通过；声卡、桌面渲染和真实延迟仍按真机清单验收 |

## 5. 证据记录模板

每次 Linux 验证至少记录：

```text
日期：
分支 / 提交：
通道：WSL 直编 / WSL CMake / vm-linux CMake
系统与工具链：
工作树是否干净：
构建命令与退出码：
测试命令与退出码：
产物路径与时间戳：
已知环境限制：
```

2026-11-29 的实际记录：

- WSL Debian + GCC 14.2.0 直编：legacy 4/4、EQ 2/2、MC 拓扑、geometry 175 项和 13 个 DSP boundary 全部通过。
- vm-linux Ubuntu 24.04 + GCC 13.3.0：从本地 bundle 快进到 `c6cf20aa`，标准 `cmake --preset linux-x64`、Ninja Release 构建成功，CTest **39/39 通过**（Windows 专属 VAIO 项不计入 Linux）。
- 当前 WSL 仍无 CMake/CTest；需要标准 CTest 证据时使用 vm-linux，不伪造 WSL CTest 成功。
- 2026-11-29 Batch 4 收尾复验：WSL Debian + GCC 14.2.0 使用全新 C++ 对象目录 `build/linux/direct-b4-final`，legacy 4/4、MC 拓扑、geometry 175 项、13 个 DSP boundary 与 `bass.mode` C API 配方均通过。vm-linux 本轮 SSH 连接超时，未把历史 VM 结果冒充本轮证据。
