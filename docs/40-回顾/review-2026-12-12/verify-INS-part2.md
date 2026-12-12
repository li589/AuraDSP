# INS-24～INS-44 对抗式复查

- 仓库：`~/workspace/AuraDSP`，feature/linux，HEAD `1df27390`（较 INS 登记的 `f40a7451` 仅多一笔审查登记提交，相关代码未变）；只读复查，未改仓库。
- 方法：逐条假设误报，打开引用位置与上下文，查调用方/守卫/现有测试是否中和；高/中均实际打开源码，低核位置陈述。个别逻辑以只读 import 在本机复现（INS-24/31 的 `resolve_signature_mode`、INS-42 的 `_resolve_modes("")==[]`）。
- 结果：**确认 21 / 存疑 0 / 误报 0**；重定级后 **高 4 / 中 14 / 低 3**（INS-26、INS-30 由高降中：均需特定前置条件——复用陈旧 installer 目录、staging 缺桥——才咬人，非默认路径必发）。
- 需裁定「是」3 条：INS-24（签名默认策略）、INS-27（test 包信任模型）、INS-38（新增卸载退出码属调用方契约变更）。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由（含关键源码证据/反证） |
|---|---|---|---|---|---|---|
| INS-24 | 确认 | 高 | 是 | S | 现有可钉 | 反证失败：`release_plan.py:142-145` 只拦显式 unsigned/skip，默认 None 不转发（:167-170），pack 侧 `signing.py:177` 默认 unsigned、`installer_build.py:38,45` 随之 skip+测试宏 ON，编排默认即出关闭验签的 Setup；现有单测 `test_packkit_unit.py:447` 甚至把默认 spawn 钉成期望行为，需改钉为拒绝。 |
| INS-25 | 确认 | 高 | 否 | S | 需新建 | `cli.py:203-204` 对每个 `dest.is_file()` 无条件 `sign_file`，`signing.py:272-299` 无后缀守卫，而 driver/portable 产物名恒为 `.zip`（`naming.py:65-67`），test/production 完整发行必在 signtool 处中途失败并留半成品。 |
| INS-26 | 确认 | 中 | 否 | M | 需新建 | 编排路径被 `release_plan.py:161-162` 强制 `--build-installer` 中和，故降中；但直调 pack 时 `installer_build.py:100-107` 复用目录只查 bootstrapper.exe+wizard/ 存在，无策略/版本/哈希印章，旧 unsigned+skip 壳可与本轮 test 签名错配全程绿灯，`post_check`（release_plan:204-211）亦不验签名者。 |
| INS-27 | 确认 | 中 | 是 | M | 需新建 | `installer_build.py:93-95` 把测试证书导出到 build/installer/dist，但 `modes.py:152-157` 只取 shell+wizard、`release_plan.collect` 只收四件，全仓无消费者；引导壳 `bootstrapper.cpp:287` WinVerifyTrust 对未入 Root 的自签名证书链验证失败，pin 救不回，且与驱动证书同名易混。 |
| INS-28 | 确认 | 高 | 否 | S | 现有可钉 | `signing.py:119-136` 对一切 `status != "Valid"`（含 HashMismatch 完整性失败）只要随包 .cer 指纹对上即 `continue` 放行且不登记 signer_thumb（连带跳过 :142-156 的一致性复核），篡改过的 .cat 可出包；现有 `test_driver_signature_gate` 的 mock 接缝可直接钉状态矩阵。 |
| INS-29 | 确认 | 高 | 否 | M | 无 | `install_vaio.ps1:157-178` install 只删设备节点后 pnputil /add-driver，从不删已暂存同名包，259+设备存在即判「已是当前驱动」；按 r52 铁律包身份不含目录签名，补签修复包被跳过、续用旧裸 .cat 仍 Code 52，uninstall 的枚举删包逻辑（:224-249）未被 install 复用；ps1 无自动化测试接缝。 |
| INS-30 | 确认 | 中 | 否 | S | 需新建 | `_verify_projectm_bridge` 仅 `prepare(build=True)` 调用（release_plan:111-135），`check_staging`（staging.py:20-25）只查 auradsp_app.exe，modes/cli 均不查桥对；缺桥需 staging 被清理/手工拼凑这一前置条件、且 App 本体仍可运行，故降中，但违反 PM-NORM-1 缺桥拒包。 |
| INS-31 | 确认 | 中 | 否 | S | 现有可钉 | 四组合均实读成立：sign+unsigned 时 `signing.py:172-177` unsigned 优先静默不签；unsigned+verify 生成验签 ON 无 pin、迟至 bootstrapper CMakeLists:20 FATAL；test 忽略显式 thumbprint（signing:245-246）；API 传入大写 `SKIP` 时 `installer_build.py:43` 非 verify 一律 OFF、绕过 release_plan 的 `== "skip"` 拦截（仅 CLI choices 挡路）。 |
| INS-32 | 确认 | 中 | 否 | S | 需新建 | `modes.py:98-115` mode_staging 不看 what_if 照常 build_driver/complete_payload_tree/刷 manifest；mode_setup 在 what_if 判断（:135）之前先 `resolve_installer_dir`（:130），带 --build-installer 时真构建且 rmtree installer dist，dry-run 不 dry 且可毁待复用构建。 |
| INS-33 | 确认 | 中 | 否 | M | 需新建 | `driver.py:83-87` 新鲜度只比 min(.sys,.cat) mtime 与源码，.sys 在 Inf2Cat 后重编（源码更旧）照样过门，签名门只验签名者不验目录哈希绑定，脱钩 .cat 可洗绿；`build_driver` 只断言 .sys 重写（:137-140）；源清单漏 .c/.rc 等一节经核对现行驱动树只有 cpp/h/inf/vcxproj、暂未咬人，属未来输入风险。 |
| INS-34 | 确认 | 中 | 否 | M | 需新建 | `driver.py:57-62` 候选已要求 sys+cat+inf 故类型分恒 3、实际只比目录内任意文件最新 mtime，备份目录被 touch 即可劫持；`toolchain.py:29-33` ASIO 规范名任意旧件压过更新别名件且不分 Debug，APO 四件各自独立选件无同批印章；driver_dir 里的陈旧 devcon 被 `_copy_driver_binaries` 先拷入、_ensure_devcon 只查存在不验架构。 |
| INS-35 | 确认 | 中 | 否 | S | 需新建 | `driver_payload.py:167-189` stage_driver_files 只覆盖写不清 dest，staging 历史遗留的额外 .sys/.inf/.cer/devcon 原样进包、旧 .cer 还会被当本轮背书；`payload.py:23-42` 不删 work 根目录旧 auraasio_driver.dll，与 2026-12-02 布局裁定冲突；签名门在组装中段（:174）而非最终 dest。 |
| INS-36 | 确认 | 中 | 否 | S | 现有可钉 | `setup_image.py:175-184` verify 只核 manifest 的 payloadSha256/payloadFiles，从不核 :71-72 登记的 wizard files 哈希，偏移只查 `off_w<off_p` 与载荷尾闭合、不查 `off_w+len_w==off_p`，flags 不验；unsigned/skip 下向导本体无完整性锚，--verify/post_check 对换向导假绿（注：manifest 本身在 ZIP-W 内，补核只能抓意外损坏、抓不了蓄意同改）。 |
| INS-37 | 确认 | 中 | 否 | S | 现有可钉 | `setup_image.py:104-128` 只读 4096 字节头解析 PE，e_lfanew/可选头超界即回落文件尾-80，签名包证书表在尾块之后必然误判；且不校验 NumberOfRvaAndSizes>4 就读安全目录第 5 项；现壳头部小故未咬人，壳一变自检假红误杀发行。 |
| INS-38 | 确认 | 中 | 是 | S | 无 | `install_vaio.ps1:284-289` 包删除失败只写日志、结尾无条件 exit 0，调用方按退出码判成败即假成功；另一面 :148 在分发前先 Test-DriverFiles，随包文件缺失时 exit 4、连不依赖随包文件的枚举删包卸载都走不了；新增失败退出码需同步向导/App 判读，故需裁定。 |
| INS-39 | 确认 | 中 | 否 | M | 无 | `install_vaio.ps1:118,198` devcon 判读靠英文 `reboot`/`Drivers installed successfully` 字符串（pnputil 已双语、devcon 未做；devcon 输出在中文系统是否本地化本机无法实测，该子项存疑），`Get-VaioDevices`（:90）无 -PresentOnly 幽灵设备计数污染 status/259/卸载残留判读，`Get-TestSigning`（:59-62）不查 bcdedit 退出码、查询失败报 False，三者中后两者已足以确认。 |
| INS-40 | 确认 | 中 | 否 | M | 需新建 | `signing.py:292` production PFX 路径把口令放进 signtool argv `/p`，同机进程列表可见，与 :29-30 注释自述的「口令走环境、绝不拼命令串」加固口径直接矛盾，且恰在真证书场景；修法需导入证书存储区改 /sha1 或登记暴露面。 |
| INS-41 | 确认 | 中 | 否 | S | 需新建 | `signing.py:187-196` 测试证书只按 Subject+私钥+未过期选最新到期者，不验 EKU/生效期/自签名；`resolve_signer_thumbprint` 无缓存，configure/导出/每产物签名各重查一次，并行打包时新证可使签名者与已钉 pin 分叉；`_run_ps` 60s 超时抛 TimeoutExpired 未被签名门的 RuntimeError 捕获（失败关闭、仅堆栈难看）。 |
| INS-42 | 确认 | 低 | 否 | S | 现有可钉 | 位置陈述属实：`cli.py:87-90` `_resolve_modes("")==[]`（已复现）主循环零产物仍「完成」rc=0，未知模式迟至 :194-197 逐个执行时才报；`--clean`（:78）无人消费，三处死导入属实；staging/verify+--sha256sums 时 produced 含目录、`hashing.merge_sha256sums` 对目录取哈希抛 IsADirectoryError；--zip-level 无范围校验。 |
| INS-43 | 确认 | 低 | 否 | M | 现有可钉 | `modes.py:149-157` payload/wizard/shell 全 bytes 驻留，`setup_image.py:91` assemble 直接 open(dest,'wb') 截断同名旧包顺序写、中途失败留同名坏包（verify/post_check 能抓，故低）；verify 对不存在路径在 :133 stat 抛堆栈而非返回 False，偏移异常时按尾块长度大读。 |
| INS-44 | 确认 | 低 | 否 | S | 无 | 文档漂移属实：driver README.txt 退出码表只到 7、脚本已用 8，目录清单列 .cer 为常备件且漏 APO 四件/引擎 DLL；`installer/windows/pack.py` 与 `modes.py:113` 仍称 staging「根 ASIO」，与 payload.py 现行布局矛盾；`signing.py:9-10` 模块头仍称证书未配置时跳过，与新模式失败关闭相反。 |
