# INS-03 驱动包 revision 与 glibc 基线执行记录（2026-12-29）

> 依据：owner 2026-12-29 对 [待处理列表-2026-12-27.md](../40-回顾/待处理列表-2026-12-27.md) §1.3
> INS-03 的选择 **A（驱动包独立 revision；glibc 基线预检 WARN，`--publish`/`--strict` FAIL）**；
> 总纲见 [待处理列表1.3六项-总纲-2026-12-29.md](待处理列表1.3六项-总纲-2026-12-29.md)。

## 1. 背景

工程部分（`index=2`、自检脚本卡号检查、发布自检逐项核对）已于 2026-12-28
落地；剩余两点：

1. 驱动包 `Version: {version}` 无 Debian revision，主包是 `{version}-1`；
   同版本修复（如 `index=2`）在已装 `0.1.0` 的机器上 apt 不会升级。
2. glibc 2.35 基线只写在文档，`release.py`/`packkit` 没有断言；当前本机
   VM 是 Ubuntu 24.04。

## 2. 口径与落地

### 2.1 驱动包独立 revision

- `installer/packkit/naming.py`：新增 `DRIVER_REVISION = 2`（驱动内容变更时
  递增；app 版本升级时 revision 可重置为 1）。
- `installer/packkit/linux/driver_deb.py`：`package_version(version)` 返回
  `{version}-{DRIVER_REVISION}`；`control` 的 `Version`、changelog 首行与
  产物名统一使用该版本。
- `LinuxArtifactNames.build("driver")`：
  `auradsp-driver-loopback_{version}-{revision}_all.deb`。
- `LinuxPlan._check_deb`：驱动包期望 `Version: {version}-{DRIVER_REVISION}`；
  主包仍为 `{version}-1`。
- 文档同步：`installer/docs/03_linux_packaging_spec.md` §1/§6、
  `installer/docs/01_distribution_architecture.md`、`installer/docs/07_...`、
  `installer/linux/README.md`、`installer/linux/driver/README.md`、
  `installer/linux/pack.sh`、`installer/linux/pack.py`、
  `installer/packkit/linux/__init__.py`。

### 2.2 glibc 基线预检

- `installer/packkit/linux/release_plan.py`：新增 `GLIBC_BASELINE = (2, 35)`、
  `_host_glibc_version()`、`glibc_gate(strict)`；`LinuxPlan.preflight(tiers,
  *, strict=False)` 加入「glibc 基线」门禁：
  - 宿主 glibc ≤ 2.35 → OK；
  - > 2.35 → 默认 WARN，`strict=True` 时 FAIL；
  - 读不到 glibc → 默认 WARN，`strict=True` 时 FAIL。
- `installer/packkit/release_api.py`：`PlatformPlan.preflight` 增加
  `strict: bool = False`；Windows/Android 实现同步签名（忽略该参数）。
- `installer/release.py`：预检与构建后复检传
  `strict=args.publish or args.strict`；交付说明卡新增 `host_glibc` 字段。
- 文档同步：`installer/docs/03_linux_packaging_spec.md` §1。

## 3. 测试

- `installer/tests/test_packkit_linux_unit.py`：
  - 命名：驱动包名 `auradsp-driver-loopback_0.1.0-2_all.deb`；
  - 元数据：`package_version`、control `Version: 0.1.0-2`、changelog；
  - 发布自检：驱动包文件名/Version `0.1.0-2`；
  - 原子输出：驱动包失败不毁旧包（`0.1.0-2`）；
  - glibc：2.35 OK、2.39 默认 WARN/strict FAIL、读不到默认 WARN/strict FAIL、
    `preflight` 透传 strict。
- 既有 `test_packkit_unit.py`、`test_release_atomic.py`、
  `test_release_clean_work.py`、`test_pack_entry_unit.py` 全绿。

## 4. 验证

- `python installer/tests/test_packkit_linux_unit.py` 全绿；
- `python installer/tests/test_packkit_unit.py`、
  `test_release_atomic.py`、`test_release_clean_work.py`、
  `test_pack_entry_unit.py` 全绿；
- `python installer/release.py --platform linux --plan` 显示驱动包
  `0.1.0-2` 与「glibc 基线」门禁；
- `python tools/run.py gate all`、`check_doc_links.py`、`doc_path_scan.py`、
  `git diff --check` 通过。
