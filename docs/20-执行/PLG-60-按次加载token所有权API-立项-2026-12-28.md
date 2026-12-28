# PLG-60 按次加载 token/所有权 API 立项与实施计划（2026-12-28）

> 依据：owner 2026-12-28 指令「PLG-60（按次加载 token/所有权 API）立项、执行、复核、提交」。
> 此前 owner 裁定为「引入按次加载 token/所有权 API；本轮不做，之后单独立项」，
> 本轮解除「本轮不做」限制，进入立项与实施。
> 执行方式：**一项一改、复查、提交，再做下一项**；不 push、不 amend、不开 PR。

## 1. 背景与问题

PLG-60 审查（`docs/40-回顾/review-2026-12-12/PLG.md`）指出：

- `module_abandon` 只是登记、无强制力；`module_close` 不查登记表；
- 「已实例化 VST2 模块永不真卸载」靠调用方纪律，任一路径对同一引用再
  `module_close` 即真卸载（`dlclose` / `FreeLibrary`），重演 Carla 卸载闪退；
- 未来新增调用方漏用 `module_abandon` 即重演毒化，且无任何断言拦截。

2026-12-28 复核确认：`module_close` 不查全局登记表是有意的——同一映像之后被
元数据扫描再次 `LoadLibrary`/`dlopen` 时引用计数 +1，那次扫描结束必须照常
close 还回自己这一份；若 close 见登记句柄就拒绝，每次扫描都会多留一份引用。
因此不能简单「close 查全局名单」，需要**按次加载 token**：每次加载得到独立
token，各自拥有自己的一份引用计数与释放策略。

现有 `test/smoke/smoke_module_abandon_contract.py` 只钉调用方纪律（VST2 实例层
零 `module_close`、扫描只在未实例化分支 close、各平台 abandon 体内无
`dlclose`/`FreeLibrary`），没有 port 层强制。

## 2. 目标

1. **按次加载 token**：`module_open_utf8` 成功返回 `ModuleLoadToken`，每次加载
   一个独立 token，拥有该次加载的一份引用计数；token 不可拷贝、只能移动；
   释放必须走 `module_release(token)`。
2. **释放策略**：
   - `ModuleReleaseMode::Close`（默认）：真正卸载（`dlclose` / `FreeLibrary`），
     适用于 CLAP/VST3 实例与从未实例化的元数据扫描；
   - `ModuleReleaseMode::Abandon`：只登记泄漏、绝不卸载，适用于已实例化的
     VST2 模块；
   - `module_mark_abandoned(token)` 只能从 Close 升级到 Abandon，不可降级。
3. **port 层强制**：`module_release` 按 token 的释放策略决定卸载或登记泄漏；
   移除公开的 `module_close` / `module_abandon` 裸句柄 API，调用方无法绕过 token。
4. **按次语义**：同一映像多次加载（实例 + 元数据扫描）得到不同 token；一个
   token 的 Abandon 不影响另一个 token 的 Close 还回自己的引用计数。
5. **迁移所有调用方**：
   - VST2 实例层：打开后立即标记 Abandon，所有失败/卸载路径只调 `module_release`；
   - VST2 元数据扫描：`TempModule` 持有 token，`VSTPluginMain` 前保持 Close，
     调用前标记 Abandon；析构只调 `module_release`；
   - CLAP/VST3 实例与元数据：保持默认 Close，`module_release` 真正卸载
     （维持 deinit/ExitDll 后真卸载重装恢复语义）；
   - 测试 `plugin_host_direct.cpp` 迁移并新增 token 行为测试。
6. **更新门禁**：`smoke_module_abandon_contract.py` 改为 token/所有权契约门禁，
   保留原有安全意图并增加 port 层强制检查。

## 3. API 设计

```cpp
enum class ModuleReleaseMode : uint8_t {
    Close = 0,    // 默认：释放时真正卸载
    Abandon = 1,  // 已实例化/实例层接管：释放时只登记泄漏，绝不卸载
};

enum class ModuleReleaseOutcome : uint8_t {
    Invalid = 0,    // token 无效或已释放
    Closed = 1,     // 已真正卸载
    Abandoned = 2,  // 已登记泄漏，未卸载
};

struct ModuleLoadToken {
    void* handle = nullptr;
    ModuleReleaseMode releaseMode = ModuleReleaseMode::Close;
    bool released = false;
    // 不可拷贝、只能移动；析构不自动释放（避免作用域退出误卸载）
};

ModuleLoadToken module_open_utf8(const char* utf8_path);
void* module_symbol(ModuleLoadToken& token, const char* symbol_name);
void module_mark_abandoned(ModuleLoadToken& token);
ModuleReleaseOutcome module_release(ModuleLoadToken& token);

inline void* module_handle(const ModuleLoadToken& token);
inline bool module_token_valid(const ModuleLoadToken& token);
inline bool module_is_abandoned(const ModuleLoadToken& token);
```

- `module_open_utf8`：失败返回无效 token（`handle == nullptr`），错误仍走
  `module_last_error` / `module_last_error_text`；A-10 可信加载路径不变。
- `module_symbol`：token 无效/已释放返回 nullptr；否则 `dlsym` / `GetProcAddress`。
- `module_mark_abandoned`：token 有效且未释放时置 `releaseMode = Abandon`；
  已 Abandon 幂等，不可降级回 Close。
- `module_release`：
  - token 无效或已释放 → `Invalid`（幂等，不重复卸载）；
  - `Abandon` → 登记到平台弃置表（去重），清空 token，返回 `Abandoned`，
    绝不调用 `dlclose` / `FreeLibrary`；
  - `Close` → `dlclose` / `FreeLibrary`，清空 token，返回 `Closed`。
- 不再公开 `module_close(void*)` / `module_abandon(void*)`；平台实现内部只保留
  私有 `close_handle` / `abandon_handle` 辅助，由 `module_release` 调用。

## 4. 实施范围

- `engine/platform/port/module.h`：token 类型、释放策略、API 声明与注释。
- `engine/plugins/platform/win32/plugin_module.cpp`、
  `engine/platform/linux/module_linux.cpp`、
  `engine/platform/android/module_android.cpp`：token 实现；移除裸 close/abandon。
- `engine/plugins/formats/vst2/vst2_instance.cpp`、`vst2_metadata.cpp`：
  迁移到 token；实例层打开即 Abandon，元数据在 `VSTPluginMain` 前标记 Abandon。
- `engine/plugins/formats/clap/clap_instance.cpp`、`clap_metadata.cpp`、
  `vst3/vst3_instance.cpp`、`vst3_metadata.cpp`：迁移到 token 默认 Close。
- `engine/plugins/tests/plugin_host_direct.cpp`：可信加载测试迁移；新增 token
  所有权行为测试（同映像双 token、Abandon 不卸载、Close 还回自己引用、重复释放
  Invalid、释放后 symbol 返回 nullptr）。
- `test/smoke/smoke_module_abandon_contract.py`：更新为 token/所有权契约门禁。
- `engine/platform/linux/README.md`：模块端口行同步 token API。
- 文档：本文、待处理列表、残留项目单、`.ai/memory/2026-12-28.md`。

## 5. 验证

1. x64 构建：`auradsp_engine`、`plugin_host_x64`、`test_plugin_direct`、
   `test_plugin_chain`、`test_plugin_control_async` 等目标编译通过；
2. `test_plugin_direct --trust-test` PASS（含新增 token 行为测试）；
3. `smoke_module_abandon_contract.py` PASS，并做反向验证（把 `module_release`
   的 Abandon 分支改成卸载、或 VST2 实例改回裸 close，门禁必须判红）；
4. 既有插件 smoke 通过：`smoke_plugin_vst2.py`、`smoke_plugin_vst2_process.py`、
   `smoke_plugin_host.py`、`smoke_plugin_host_process.py`、`smoke_plugin_metadata.py`、
   `smoke_plugin_probe_api.py`、`smoke_plugin_scan_host_isolation.py`、
   `smoke_plugin_arm64_host.py`、`smoke_win32_plugin_host.py`；
5. WSL Debian `g++ -std=c++20 -fsyntax-only` 覆盖 POSIX 模块实现与格式源；
6. `python tools/run.py gate all` 13/13、`check_doc_links.py`、`doc_path_scan.py`、
   `git diff --check` 通过。

## 6. 风险与边界

- token 不可拷贝，调用方必须用移动赋值；`module_release` 清空 handle，避免
  释放后继续 `module_symbol` 或重复释放。
- 析构不自动释放：挂死线程/隔离实例仍可能引用模块，自动释放会误卸载；与既有
  「挂死线程只泄漏不卸载」语义一致。
- 弃置表仍为进程级静态登记（去重），不 AddRef；按次 token 保证扫描 close 只
  还回自己那一份引用计数。
- CLAP/VST3 维持真卸载（deinit/ExitDll 后工厂毒化靠真卸载重装恢复）；VST2
  实例层与已实例化元数据扫描维持 Abandon。
- A-10 可信加载（句柄锁定 + 身份复核）不变，仅把返回的裸句柄包进 token。

## 7. 执行记录

| 项 | 提交 | 结果与验证 | 残余/备注 |
|---|---|---|---|
| 立项文档 | `143d476f4` | 本文落盘 | — |
| port token API 与三平台实现 | `fd677e70b` | `module.h` 新增 `ModuleLoadToken`/`ModuleReleaseMode`/`ModuleReleaseOutcome`/`module_mark_abandoned`/`module_release`，移除裸 `module_close`/`module_abandon`；Win32/Linux/Android 三平台实现按 token 策略强制 Close/Abandon；VST2 实例层打开即 Abandon、VST2 元数据 `VSTPluginMain` 前标记 Abandon、CLAP/VST3 保持默认 Close；`plugin_host_direct.cpp` 迁移并新增 token 行为测试 | — |
| VST2/CLAP/VST3 调用方迁移 | `fd677e70b` | 同提交完成；x64 `auradsp_engine`/`plugin_host_x64`/`test_plugin_direct`/`test_plugin_chain`/`test_plugin_control_async` 与 ARM64 `plugin_host_arm64` 构建通过；`test_plugin_direct --trust-test` 32 项 PASS；WSL Debian `g++ -std=c++20 -fsyntax-only` 覆盖 `module_linux.cpp`/`module_android.cpp` 与 6 个格式源通过 | — |
| 测试与门禁更新 | `6c5289018` | `smoke_module_abandon_contract.py` 改为 token/所有权契约门禁；反向验证 3 处变异（Abandon 分支加 FreeLibrary、VST2 实例改裸 close、VST2 元数据析构改裸 close）全部判红；既有插件 smoke（`smoke_plugin_vst2*`、`smoke_plugin_host*`、`smoke_plugin_metadata`、`smoke_plugin_probe_api`、`smoke_plugin_scan_host_isolation`、`smoke_plugin_arm64_host`、`smoke_win32_plugin_host`）通过；`smoke_platform_isolation`/`smoke_linux_source_table`/`smoke_android_source_table` 通过 | — |
| 文档收尾 | 本提交 | 更新本文执行记录、待处理列表、残留项目单、LP 计划注记与 `.ai/memory/2026-12-28.md`；`gate all` 13/13、`check_doc_links`/`doc_path_scan`/`git diff --check` 通过 | — |
