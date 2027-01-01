# RV18 审查：installer / tools / test /.github（8987dd44..62c4c6f7）

> **附录订正（2026-12-22，RV22-MISC-04）**：本文汇总表/摘要计数曾于 2026-12-21/22 随修复进度原地改写（非附录标注），与「dated 记录原文不动」口径不符；现行汇总反映改写时点状态，原始结论见 git 历史（`d43c1fc3` 版）。正文条目下方的带日期标注为合规附录。今后状态变化只追加标注、不改汇总原文。

范围：166 文件 +5324/−1108（smoke 130 文件）。只读审查；唯一实跑
`python3 -B tools/gen/gen_apo_param_layout.py --check`（rc=0）。

## 既有报告复核（docs/30-审查/近2日改动全面代码审查-2026-12-18.md，本范围条目）

| 条目 | 结论 | 证据 |
|---|---|---|
| M-1 APO 生成物漂移 | **真修** | `--check` rc=0；生成物与 ApoShared 三方版本 21 全等。但 smoke 侧精确计数被放宽，见 RV18-TLS-03 |
| M-3 导出集 66→69 | **真修** | `smoke_linux_engine_exports.py:106` 已钉 69 |
| M-9 Android production opt-in | **真修（RV18-TLS-01 补）** | 四变量齐备时 `run_pack` 自动升 production（`release_plan.py:170-182`），`post_check` 同口径复算（`:240-245`）；测试 12/12 |
| M-10 smoke_deesser 三缺陷 | **真修** | 缺产物 rc=2（:20-24）；off_lf 移到关闭态（:171）；2ms 包络阶跃用例已迁移（:228 起） |
| M-11 rc=2 语义混同 | **已修（具体缺陷）** | worker 异常改 return 1（`smoke_asrc_safety.py:209/216/223`）；argparse 经 `SmokeArgumentParser` 退出 1；`smoke_skip_contract` 已钉。T11 的 2=整脚本跳过保留，strict 仍 opt-in |
| H-1 关联 smoke 盲区 | **真修** | `smoke_asio_string_params.py` 已抽 `parts.add('id=')` 字面量 + 反向自检含 bandpack；loader 清单含 `comp.bandpack` |
| L-11 gate check_args | **真修** | RV18-TLS-05：`tools/run.py:350-353` 单目标 gate 无显式参数时同样注入 `check_args`，`gate engine-map` 不再走生成写盘 |
| L-12 反向自检恒真 | **未修** | `smoke_chain_order_atomic.py:59-61`、`smoke_plugin_scan_host_isolation.py:76-81` 仍只断言合成串含字面量 |
| L-13 lat>=0 恒真 | **未修** | `test_cross_system_verify.py:110` 仍 `assert lat >= 0`（c_uint32） |
| L-14 push_via_api | **已修** | RV18-TLS-04：仅 404 走新分支；回退 GET main 已包异常；POST/PATCH ref 422 失败打印 gh 错误后退出；`gh_http_status` 单测 404/401/网络覆盖 |
| L-15 bootstrapper 分脑 | **部分修** | 精确 token 解析 + 参数矩阵已加；`--uninstall --mode install` 时 bootstrapper 判卸载、wizard 收原参数，测试只断言保护清单不断言 wizard 模式判定 |

打包完整性核对（本轮 diff 未触碰、保持完好）：驱动 `.cat` 签名者校验
（`installer/packkit/windows/signing.py:164-185`，载荷内每只.cat 验
Authenticode）、projectM 缺桥拒包（`windows/release_plan.py:130-141`）、
payload 单一真相未被本轮改动绕过。CI 无 continue-on-error 新增；
ci.yml 新增 Windows ctest 三用例与 Dart 门禁 env 均为加强。

## 新发现

### RV18-TLS-01Android production 验签仍 opt-in，缺省可交付 debug 签名（M-9；后续已修）
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置：`installer/release.py:155`（`--signature-mode` 缺省 None）、
`installer/packkit/android/release_plan.py:212,223-234`
- 证据：本轮只让 production 模式内验签失败/工具缺失/debug 签名 fail-closed；
缺省路径 debug 签名仍仅 warn。Windows 侧 INS-24 已自动升 production，
Android 未对齐。测试 `test_post_check_debug_fails_only_in_production`
把该口径钉成了预期行为。
- 影响：`release.py --platform android` 不带参数即可把 debug 签名
APK/AAB 送进交付目录。
- 后续（RV18-TLS-01 补）：签名四变量齐备时已自动升 production；未配置 keystore
  仍 warn-only（2026-12-04 裁定），如要「缺省即强制」需另立政策变更。

### RV18-TLS-02rc=2 跳过语义仍可吞真实失败，且 CI/verify 未启用 strict（M-11；后续已修）
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置（历史）：`test/runner.py` rc==2→SKIP、
`test/smoke/smoke_asrc_safety.py`（worker 任意异常曾 return 2）、
`.github/workflows/ci.yml:133`（`runner.py --smoke` 无 strict）、
`tools/run.py:430-433`（verify 把 smoke 全跳过 rc=2 当 SKIP 继续，
最终可全绿）
- 后续：worker 异常已改 return 1；argparse 经 `_skip.SmokeArgumentParser` 退出 1；
`smoke_skip_contract` 增补断言。runner strict（`--strict-env-skip`/
`AURADSP_SMOKE_STRICT`）仍为发布门可选，CI 未默认启用。

### RV18-TLS-03smoke_apo_param_layout 精确计数改下界，槽数/版本/偏移回退不再被发现
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置：`test/smoke/smoke_apo_param_layout.py:205`（count>=400）、
`:224`（ver>=13）、偏移仅双侧相等
- 证据：原钉 345/v8/29156 精确值，现 417 槽/v21 也只验下界；生成物
若回退到旧版（≥400 槽、≥v13）smoke 仍绿。生成器 `--check` 是精确
比对且本轮 rc=0，但 smoke 未实跑 --check 的独立摘要断言（报告
§5 #17 建议未落地：仍只比 C/Dart 两侧 sha 相等）。
- 建议：smoke 内独立断言 sha16(engine_param_table.h)==声明摘要，
或直接调生成器 --check 并以 rc 判红。

### RV18-TLS-04push_via_api 把任意 gh 失败当分支不存在（L-14；后续已修）
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置：`tools/build/push_via_api.py:122-129,268-272`
- 证据：`except CalledProcessError` 不分 404/401/限流/网络，一律以
main 为基线走创建 ref 路径；POST refs 的 422 仍未捕获。401 时会
误报「远端分支不存在」并尝试建分支，掩盖鉴权问题。
- 后续：只对 404 走新分支；401/限流/网络原样报错退出；回退 GET main 已包
  异常；POST/PATCH ref 失败打印 `gh_error_text` 后返回 1。

### RV18-TLS-05gate 单目标仍可写盘；gate 全跳过返回 0
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置：`tools/run.py:352-356`（单目标 `run_tool(tool, targets[1:])`
不注入 check_args）、`:317-346`（members 全因缺前置跳过时
results 为空、failed 为空 → return 0）
- 证据：`python tools/run.py gate engine-map` 仍走生成分支改写已跟踪
的 `engine/auradsp_engine.map`；`gate all` 在当前平台无可跑项也
return 0（:319-321）。
- 建议：单目标同样注入 check_args（用户显式传参时除外）；全跳过
返回 2 与 smoke 口径对齐。

### RV18-TLS-06gen_apo_param_layout 版本注释与常量脱节
**【2026-12-29 复核已完成】** 已修（提交 `c893c849b` / `248557e89` / `4294a2d76` 等；见 `residual-recheck-2026-12-24.md`）。
- 位置：`tools/gen/gen_apo_param_layout.py:143-155`
- 证据：注释最高写到 v20（deesser.channels），常量已 21（band knee
追加未登记版本注释）。三方实际版本一致（21），仅登记缺口；
下次追加易误判版本递增点。
- 建议：补 v21 注释行。

## smoke 凑绿普查结论
62 个 ≤2 行改动均为 return 0→2 跳过语义迁移，未删断言；新增 smoke
（deesser/spatial/front_state_reset/engine_guards 等）为真实行为断言；
未发现容差放宽。残余假绿面集中在 RV18-TLS-02/03 与 L-12/L-13。

---

> **2026-12-26 路径/命令口径更新**：`tools/build/{fetch_via_api,push_via_api,download_release}.py` → `tools/remote/`；`tools/build/{patch_flutter_tester_profiler,scan_engine_strings}.py` → `tools/probes/`；`tools/build/build_watch_dex.py` → `installer/build/android/build_watch_dex.py`；`tools/themes/resource_pipeline/build_packages.py` → `installer/build/resources/build_packages.py`（旧路径保留薄壳转发）；`sync_artifacts.py`、`verify_dll_copies.py`、`win_env_sanitize.py`、`progress_ui.py` 四个共享 helper 保留在 `tools/build/`。三端命令统一为 `build --platform <p>` / `pack --platform <p>`（`build-<p>` / `pack-<p>` 为等价别名），一键构建并打包统一 `pack --platform <p> --build`；`--config` 三端同名同义；Android HAL 由构建层自动构建；`build-windows --package` 仅遗留兼容。详见 `docs/10-架构/三端构建命令统一与README口径规范-2026-12-26.md` 与 `docs/10-架构/构建打包命令与参数总表-2026-12-26.md`。本文原文保留作历史记录。
