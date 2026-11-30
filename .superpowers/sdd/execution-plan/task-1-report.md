# Task 1 Report: GATE-1A ABI 一致性

## Status

PASS — ABI 一致性门禁已从预期 RED 修复到 GREEN；未修改或跳过任何断言。

## RED evidence

在任何 Task 1 代码修改之前，运行现有 ABI 一致性检查：

```text
PYTHONIOENCODING=utf-8 python tools/bin/abi_consistency.py
```

Exit code: `1`

Exact output:

```text
[FAIL] ABI 不一致（导出 64 个 + viz 帧 + 三座桥 107 个符号，问题 2 项）：
  - 导出 auradsp_channel_peaks 在 auradsp_ffi.dart 无绑定
  - [B1] vb.def 导出了 ab_viz_channel_peaks，但头文件没有声明（调用方 include 本头拿不到原型）
```

失败项与 Task 1 brief 完全一致：缺少 `auradsp_channel_peaks` 的 Dart FFI 绑定，以及 `ab_viz_channel_peaks` 的头文件声明。

## Files changed

- `app/auradsp_app/lib/engine/auradsp_ffi.dart`
  - 新增 `channelPeaks` 绑定：`Int32 Function(Pointer<Void>, Pointer<Float>, Int32)`，符号名为 `auradsp_channel_peaks`。
- `core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.h`
  - 新增 VB 专属声明：`VBB_API int ab_viz_channel_peaks(float* out, int count);`。
- `.superpowers/sdd/execution-plan/task-1-report.md`
  - 本报告。

Verified without editing:

- `engine/auradsp_engine.def` 已导出 `auradsp_channel_peaks`。
- `engine/auradsp_engine.h` 已声明 `int32_t auradsp_channel_peaks(auradsp_handle h, float* out, int32_t count);`。
- `core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.def` 已导出 `ab_viz_channel_peaks`。
- `core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp` 已实现 `extern "C" int ab_viz_channel_peaks(float* out, int count)`。

## GREEN evidence

使用与 RED 完全相同的命令复跑：

```text
PYTHONIOENCODING=utf-8 python tools/bin/abi_consistency.py
```

Exit code: `0`

Exact output:

```text
[PASS] ABI 一致：.def/engine.h/ffi.dart 三处 64 个符号逐一对应，元数全部一致
[PASS] version script 一致：.map global 符号集与 .def 恒等（64 个）
[PASS] 几何快照布局一致：C/Dart 3 字段 / 16 字节
[PASS] viz 帧布局一致：11 字段 / 1600 字节，C 头 ↔ Python 镜像逐字段对齐，无重复镜像
[PASS] 三座桥 ABI 一致：3 座桥共 107 个导出与头文件声明 1:1，Dart 硬绑定符号齐全、元数一致
```

## Self-review

- `auradsp_channel_peaks`：C 头与 `.def` 均为 3 参；新增 Dart NativeFunction 绑定同为 3 参，返回类型对齐 `int32_t`。
- `ab_viz_channel_peaks`：`VmBridge.cpp` 实现与 `VmBridge.def` 导出均为 2 参；新增 `VmBridge.h` 声明同为 2 参。
- 未修改 `tools/bin/abi_consistency.py`，未削弱、删除或跳过任何断言。
- 未修改 RT/audio 行为、导出表或版本脚本。
- 未触碰、暂存或删除无关的 `promo-site/` 与 `docs/superpowers/` 变更。
- `git diff --check` 对 Task 1 代码文件通过；仅有 `VmBridge.h` 的 CRLF→LF 规范化提示，无空白错误。

## Concerns

- 无阻断项。
- 按 Task 1 范围未执行完整 Flutter/原生桥构建；本次验收依据为现有 ABI 一致性门禁。
- 按约束未使用 AOCI/CodeGraph，未执行 AOCI 维护。
