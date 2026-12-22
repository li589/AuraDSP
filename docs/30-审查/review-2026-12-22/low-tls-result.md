# 低危清理结果：tools/installer/test/docs 分区（2026-12-22）

工作树 ~/workspace/low-tls（low-fix-tls，基线 9de8d6d4），未 push。
提交：f46f1bec（tools 门禁/生成器/bat）、d1a91b00（installer/test）、
dfda7da0（TLS-38/152 + MISC 残余）。

## diff-tools 低危 19 条逐条判定

| 条目 | 判定 | 证据 |
|---|---|---|
| TMP-TLS-05 | 已修核销+补修 | unreadable→rc=2/段边界在位；补 scan 早退元组不一致、toolchain 配置损坏/git ls-files 失败计 unreadable |
| TMP-TLS-10 | 本次修 | 豁免命中计数输出（文本逐前缀+JSON exempt_hits），实跑 17 处；不收窄口径 |
| TMP-TLS-12 | 本次修 | QUARANTINED 改 dict 带复核日期 2027-01-22+跟踪标注，过期点名；到期转失败属门禁强度，跳过登记 |
| TMP-TLS-13 | 本次修 | l10n_freshness 异常兜底 ERROR；arb/output 路径从 l10n.yaml 解析，逃逸 ERROR |
| TMP-TLS-14 | 本次修 | gen_apo 关键校验改 _require 显式 raise，bool 排除，ENGINE_ONLY stale 检查新增；-O --check rc=0 |
| TMP-TLS-15 | 已修核销+补修 | argparse 严格/一次性明示在位；补重复 slot 校验、retired 原 type 保留；登记 CI 跳过（一次性工具） |
| TMP-TLS-16 | 已修核销 | push_via_api 两处统一捕获四类异常 |
| TMP-TLS-17 | 已修核销 | clean_and_organize 惰性解析、异常带原因、相对路径拒绝 |
| TMP-TLS-18 | 已修核销 | toolchain export_shell 转义+android broken 检查 |
| TMP-TLS-19 | 本次修+核销 | vcvarsall 查 ERRORLEVEL 在位；bat 加 PYTHON 契约注释+剥引号兼容（未 Windows 实跑） |
| TMP-INS-03 | 已修核销 | Kits 候选根累积+10 归一+验存在，模拟回落实证 |
| TMP-INS-04 | 已修核销 | 八值选项不吞开关、拒 /silent /S，用例覆盖 |
| TMP-INS-05 | 本次修 | devcon 拷入前验 Authenticode Valid+签名者；sign_file 签后复验指纹；新增 8 例 |
| TMP-INS-06 | 本次修 | elevation 矩阵改向导等价解析断言+悬空/值位置两形状；wizard 8 值选项循环用例（flutter test 环境缺 gtk 未实跑） |
| TMP-TST-08 | 本次修 | apo_param_layout 变异全槽 (id,type,state) 逐项比对 |
| TMP-TST-10 | 已修核销 | allowScanOnly 赋值语义已钉，smoke PASS |
| TMP-TST-11 | 本次修 | 实测差 0.0017，判据收紧差<0.05/下限>0.05，smoke_comp PASS |
| TMP-TST-12 | 残余补完 | 三形态扫描+后两形态反向自检 |
| TMP-TST-13 | 部分已修+补完 | LFE 标签/g7 去重在位；runner 128 条缩进补齐，registry PASS |

## diff-misc 剩余低危

- MISC-05 已修（本轮更新 checked 1001→1011 与实跑一致，missing 169 吻合）
- MISC-06 已修（本轮补全大写变体，check-ignore 实测 CREDENTIALS/API_KEY 忽略）
- MISC-07 跳过（AOCI，按任务）
- MISC-08 已修核销；MISC-09 已修核销（13/13 入索引，.tmp 断裂已登记不补造）

## TLS-38 / TLS-152 残余

- TLS-38 已修：fetch 后 reset 前第二次干净复核；ignored→tracked 预检（目录前缀+大小写不敏感）冲突中止点名。test_push_via_api 18 OK 含真实 git 端到端。
- TLS-152 已修（下限量级未动，属裁定）：copy 原子化（临时文件+os.replace）；旧清单手工条目抹除警告清单；陈旧清理带安全围栏（逃逸/符号链接/manifest 本身/新产出跳过），坏清单跳过清理。test_resource_pipeline 40 OK。

## 验证汇总

tools 单测：path_gates 32、l10n_freshness 23、dart_gate_resolver 7、gen_apo_layout 6（新增）、gate_scans 14、run_registry 10、push_via_api 18、resource_pipeline 40、fetch_via_api 11 全 OK；门禁实跑 hardcoded/doc_path self-check+全量 rc=0，gen_apo --check 与 -O --check rc=0。installer/tests 9 文件 rc=0（elevation 非 Windows SKIP）；smoke PASS：comp、apo_param_layout、skip_contract、plugin_scan_host_isolation、runner_registry。wizard dart analyze 0，flutter test 因 VM 缺 gtk/xi 未实跑新用例。

## 跳过登记

TLS-12 到期转失败、TLS-15 登记 CI、TLS-152 计数下限量级、MISC-07 AOCI——均属门禁强度/裁定/按需维护，未动。
