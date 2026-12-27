# INS 分区逐项复查（阶段二）

- 输入：`INS.md` 102 条；仓库 `~/workspace/AuraDSP`，feature/linux，复查 HEAD `1df27390`（登记基线 `f40a7451` 之上仅审查登记提交，installer 源码未变）。只读复查，未改仓库。
- 方法：逐条对抗式假设误报，打开引用位置与上下文，查调用方/守卫/既有测试（含分区外 smoke/workflow）是否中和；高/中逐条打开源码，低核位置与陈述。分五组并行复查后统一汇总校准。
- 重定级口径：高=运行时崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、提权/安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。

## 汇总计数与分布

- 结论：确认 **99** / 存疑 **1** / 误报 **2**（共 102）。
- 新定级（全部 102 条，含误报/存疑的残余定级）：高 **8** / 中 **61** / 低 **33**；其中确认条目：高 **8** / 中 **60** / 低 **31**。原登记高 20 / 中 59 / 低 23，高大幅收敛主要因：需误入旧入口/特定前置条件才咬人者降中（INS-02/05/26/30）、纯文档误导降中/低（INS-89/94/96 等）、测试假绿按口径归中（INS-67/68/71/72）、2 条被分区外守卫证伪（INS-69/70）。
- 需裁定：是 **15** / 否 **87**。工作量：S 75 / M 27 / L 0。测试接缝：现有可钉 61 / 需新建 34 / 无 7。
- 误报 2 条：INS-69（分区外 smoke 已字面量钉三库含 projectM 桥）、INS-70（windows-installer workflow 在提权步前已构建 flutter/cmake，SKIP 在 CI 不可达）；两者残余小项已在表内注明并定低。
- 存疑 1 条：INS-61（junction 被 Dart `Directory.delete(recursive:true)` 跟随删除目标一节缺 Windows 真机语义证据；链接实体不清理一节确凿）。

## 确认 + 无需裁定 + 高（7 条）

- INS-01 Linux 发布编排必崩：run_pack 签名未跟上 release_api 新增参数
- INS-25 test/production 签名被套到 driver/portable 的 zip 产物上，完整发行必然在 signtool 处失败
- INS-28 .cat 签名门把 HashMismatch 等非 Valid 状态一律按「测试签名未受信」放行，只要随包 .cer 指纹对得上
- INS-29 install_vaio.ps1 的 install 不先删旧 DriverStore 包，补签修复包会被 pnputil 按包身份跳过、续用旧未签名 .cat
- INS-45 提权卸载的 install_manifest.json 无完整性钉定且 installDir 不校验，可指向任意目录删文件/执行
- INS-46 提权向导执行旧安装目录内未验真的 exe/ps1/DLL（APO 分离、卸载驱动、ASIO 反注册）
- INS-47 覆盖升级备份步未做路径守卫，旧清单相对路径可穿越读写

## 确认 + 无需裁定 + 中（48 条）

- INS-04 交付工作目录可复用旧产物，且无「四件哈希与上轮比对」代码执行点
- INS-06 --build 被构建前门禁挡住、--dry-run 要求现成 bundle，干净树两条路都走不通
- INS-07 Linux 档位不校验取值：未知档位预检显示 OK、addons/none 预检文案说谎
- INS-08 Linux 预检不查 CPU 架构，aarch64 上会产出名为 amd64/x86_64 的包
- INS-09 bundle 内绝对/逃逸符号链接原样进包，必需件校验还顺着链接放行
- INS-10 projectM SDK 现存即盲信：vendor 更新后旧 SDK 静默进包，无来源/新鲜度校验
- INS-12 默认层生成靠全局标记文件，并发打包互相踩踏；陈旧 manifest 可冒充生成成功
- INS-13 AppImage 工具预检文案与实际行为相反：哈希不符不是「会重新下载」而是直接失败
- INS-14 Linux 交付自检只验封装可读，不验内容/版本/projectM 件，错包也能过
- INS-15 deb/portable/driver 产物就地直写最终路径，失败即毁掉上一份好包
- INS-26 复用 installer 构建目录无策略/新鲜度印章：旧向导、旧 pin、旧验签开关可与本轮签名模式错配且全程绿灯
- INS-30 projectM 缺桥只在「编排 + --build」时复验，直调 pack 与复用 staging 的发布可静默缺桥出包
- INS-31 签名策略组合校验不完整：矛盾组合静默改义或迟至 CMake 才失败
- INS-32 --what-if 在 staging 与 setup+build-installer 路径有真实副作用，dry-run 不 dry
- INS-33 驱动新鲜度门只比源码与 .sys/.cat 的 mtime，不验目录哈希绑定与 INF 产物，脱钩的 .cat 可洗绿
- INS-34 驱动/APO/ASIO 产物发现按「递归找最新 mtime」选件，可混选陈旧备份、Debug 与不同批次的四件
- INS-35 载荷组装不清理 dest 陈旧文件，旧 driver 件与根目录 ASIO 副本可继续随包
- INS-36 Setup 自检不验向导清单哈希与偏移闭合，ZIP-W 内向导被替换仍判 OK
- INS-37 签名后 Setup 的尾块定位只读 4KB 头且不验 PE 数据目录数，存疑的边界可误判
- INS-39 install_vaio.ps1 的成败判读依赖英文 devcon 输出与未过滤的 PnP 枚举，中文系统/幽灵设备下误判
- INS-40 PFX 口令经 signtool 命令行 /p 传递，进程列表可见，与 INS-13 的环境传递口径不一致
- INS-41 测试证书按主题名复用且每签一文件重查证书库，选错证/竞态可致 pin 与签名者不一致
- INS-50 系统工具裸名调用 + 工作目录指向用户可写目录，存在 exe 种植劫持
- INS-52 完成页以管理员令牌直接启动主应用/notepad/control
- INS-53 原生进程枚举固定 4096 PID 缓冲，超限静默截断
- INS-55 载荷预检逐文件 readBytes 全量入内存且整包解码两遍
- INS-56 Process.run().timeout 不杀子进程，驱动/APO/音频服务操作超时后成孤儿继续跑
- INS-57 注册表快照写回把 DWORD 按十进制解析，reg query 输出为十六进制，类型被改成 REG_SZ
- INS-58 回滚副作用标记无条件置位，写失败也执行撤销、可能删掉用户原有注册值
- INS-59 退出后清理脚本对目录型 leftover 无 -Recurse 会在隐藏窗口挂起；提权且无 session 时 leftover 被静默丢弃
- INS-60 提权校验只认 --elevated 标志不认令牌，setupExe 位置在提权时未限定于受保护 session
- INS-62 解压目标父目录链不查 junction，词法 isWithin 挡不住链接重定向
- INS-67 validate_files 对空集/未知文件名返回无问题，post_check 可假绿
- INS-68 verify_apk 工具 rc=0 但无证书输出时判「正式签名」，且验签函数零单测
- INS-71 check_ksu_zip 对 module.prop 缺 version/versionCode 放行
- INS-72 提权 harness 的坏 ACL 分支是死代码，验签 mock 恒成功恒对指纹
- INS-73 resolve_apk 硬编码 v0.1.0 split 名，版本升级后静默装错包
- INS-74 驱动 .cat 签名门测试只覆盖单 cat Valid，r52 相关面未测
- INS-75 ELF 解析对畸形 phentsize 抛未捕获 struct.error
- INS-76 check_aab 不查多余 ABI，与 check_apk 口径不一致
- INS-78 cmd_unlock stdin 失败回退 argv 重输凭据，尝试次数与明文面未测
- INS-79 wait_boot 离线证据漏 adb 真实报错格式
- INS-81 四件哈希证据不足：delivery 只测三件且清单只数行数
- INS-83 wizard 进程枚举测试空表也过，INS-9 非 Windows 记 PASS 而非 SKIP
- INS-84 KSU zip 命名测试用 vv 前缀假格式，真实产物名未钉
- INS-90 --allow-unsigned-driver 降级开关未见于任何分区文档，07 声称签名门仅 staging 降级
- INS-95 ASIO/桥 DLL 名全线过期：auraasio_bridge/auravaio_bridge/auravm_bridge 与 portable.dat 均不存在于现行载荷口径
- INS-97 --build-installer 新鲜度与 staging/包内抽验、四件哈希比对等操作纪律未进分区文档

## 逐条复查表

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| INS-01 | 确认 | 高 | 否 | S | 现有可钉 | `release.py:344-347` 无条件转发 `signature_mode/setup_signature_check`，而 `linux/release_plan.py:151-153` 的 `run_pack` 无此二参，内存复现抛 `TypeError: unexpected keyword argument 'signature_mode'`，Linux 编排真打包与 `--dry-run` 必崩且无守卫中和。 |
| INS-02 | 确认 | 中 | 是 | S | 需新建 | 四支 `build_*.sh` 仍可执行、子目录 README 仍称其为实现且由 `pack.sh` 调用，但脚本只查旧四件不查 projectM 桥/核心（`build_appimage.sh:21-24`）、AppImage 就地直写目标（`:72`）；正式 packkit 路径不受影响、需误入旧入口才产出缺门禁的同名包，故由高降中，删 vs 保留参考形态需裁定。 |
| INS-03 | 确认 | 中 | 是 | S | 现有可钉 | `driver_deb.py` 的 `MODPROBE_CONF` 只有 `enable=1`、自检脚本无卡号 WARN，而旧 shell（`build_driver_deb.sh:32,48-55`）、driver README 与三语 l10n 均为 `index=2 enable=1`，且驱动包 Version 无 Debian 修订号（主包 `deb.py` 为 `{version}-1`），同版本修复无法经 apt 升级投递；`hw:Loopback` 按名可用故非高，版本策略需裁定。 |
| INS-04 | 确认 | 中 | 否 | M | 现有可钉 | `release.py` 的 `work_dir`/档位 `out_dir` 均 `exist_ok=True` 复用，`expected_artifacts` 只按名推路径、`deliver.materialize` 只查 `is_file()`，无 mtime/本次产出断言，全仓亦无与上一轮 SHA256SUMS 的比对执行点，旧包可冒充本轮且清单自洽。 |
| INS-05 | 确认 | 中 | 是 | M | 现有可钉 | `release.py` 门禁只有版本/git 头（dirty 仅 WARN）/平台，不查分支=main、tag 对应与 CI，`_git()` 不看 returncode 使 rev-parse 失败也呈 head=unknown、dirty=False 的 OK；但 deliver 轮次含测试交付、`--publish` 未接线靠手工投放，是否设硬门或加发行档位需裁定，故由高降中。 |
| INS-06 | 确认 | 中 | 否 | M | 现有可钉 | `release.py` 先 `preflight()` 后 `prepare(build)`，Linux preflight 把 bundle 缺件列 FAIL，干净树 `--build` 被自己要构建的 bundle 挡下；`--dry-run` 转调 pack `--what-if` 后 `staged_bundle` 先 `check_bundle` 同样 die，`cli.py` 的 `--build --what-if` 还显式跳过构建，直调 `pack.sh --build` 是唯一绕行。 |
| INS-07 | 确认 | 中 | 否 | S | 现有可钉 | `normalize_tiers`（`linux/release_plan.py:129-136`）只查数量不查取值，preflight 对未知档位/addons/none 一律 `required=()` 显示「core：bundle 自带」OK，而 addons 实际需资源包、bogus 要到 pack.py 的 argparse choices 才以子进程 traceback 拒绝，预检结论说谎。 |
| INS-08 | 确认 | 中 | 否 | S | 现有可钉 | preflight 平台门只查 `sys.platform=="linux"`，`platform.machine()` 仅拼文案，`check_bundle` 只查存在与执行位不读 ELF e_machine，而产物名/deb control 写死 `amd64`/`x86_64`，异架构机拿现成 bundle 打包可全程绿灯产出架构标注不符的包。 |
| INS-09 | 确认 | 中 | 否 | S | 现有可钉 | `check_bundle` 用跟随链接的 `is_file()` 判必需件，staged/deb/appimage 均 `copytree(symlinks=True)`、portable 顶层 `copy2(follow_symlinks=False)`，perms 对链接一律跳过，无一处校验链接目标落在 bundle 内，绝对/逃逸链接原样进包到用户机断链并泄漏构建机路径。 |
| INS-10 | 确认 | 中 | 否 | M | 需新建 | Linux `_build_projectm`（`linux/build.py:91-118`）见 SDK `.so` 存在即复用、只查头文件，Windows `projectm.py:57-99` 见 `.lib` 即复用且 `stage` 先拷桥后拷核心、缺 DLL 时半更新 staging，两侧均无 vendor 来源/新鲜度印章，vendor 升级后旧 libprojectM 静默进包。 |
| INS-11 | 确认 | 中 | 是 | M | 现有可钉 | `resources.py` 中 `SHA256SUMS.txt` 缺失时 `expected_sums` 为空、逐包对账整段跳过，`addons` 对 core/full 缺失静默跳过只剩 addon 也合并，`_extract_pack` 的 user_data 隔离只认正斜杠 `user_data/` 前缀而 `user_data\evil`/`./user_data/` 在 Windows 落入同一目录不被拦截；资源包自产、威胁有限故中，清单缺失降级口径需裁定。 |
| INS-12 | 确认 | 中 | 否 | M | 需新建 | `defaults.py:44-72` 把目标路径写进源码树固定标记文件 `.auradsp_emit_defaults` 且 finally 删除，并发打包互相覆盖/误删、强杀残留，成功判据仅 `defaults/manifest.json` 存在使陈旧 manifest 可冒充本轮生成，flutter test 亦无超时。 |
| INS-13 | 确认 | 中 | 否 | S | 现有可钉 | `appimage.preflight` 对缓存哈希不符报「会重新下载」的 WARN，但 `fetch_pinned` 只在文件缺失时下载、哈希不符删缓存后 die，本轮必失败重跑才自愈；`_download` 临时名固定 `.part` 使并发下载互相截断，`read_pins` 重名后行覆盖、sha 只查长度、url 不要求 https（靠哈希兜底）。 |
| INS-14 | 确认 | 中 | 否 | M | 现有可钉 | `linux/release_plan.py:190-216` 的 `post_check` 对 deb 只看 `dpkg-deb --info/--contents` 的 rc 且丢弃输出、tar 只查顶层目录名、AppImage 只查执行位+ELF magic，不核 Version/projectM 件/modprobe 内容，未知后缀静默跳过，`ver` 为空时直接 KeyError，错包/旧包可穿过自检。 |
| INS-15 | 确认 | 中 | 否 | S | 需新建 | AppImage 已改临时文件+`os.replace`，但 deb/driver_deb/portable 仍把 dpkg-deb/tar 输出直写 `out_dir` 最终名（`deb.py`、`driver_deb.py`、`portable.py` 的 build 尾段），中途失败即在最终路径留截断文件并毁掉上一份好包，直调 pack 时危害实在。 |
| INS-16 | 确认 | 低 | 否 | S | 现有可钉 | `apply_resources(kind="none")` 不看 what_if 直接 rmtree（现调用方传副本故未酿祸，Linux `staged_bundle` 的 what-if 亦不复制，危害在 Windows `prepare_staging_copy` 的整树复制+写 build-info 与函数契约本身），`parse_only(",")==()` 经内存复现且 cli 打印未选中后 rc=0 假绿。 |
| INS-17 | 确认 | 低 | 是 | M | 现有可钉 | `archives.py` 头注释称排序使 zip 逐字节可复现，但 `zf.write` 写入 mtime/权限位、空目录被 rglob 丢弃、符号链接被解引用；portable 注释其实已明示「不可复现性口径」属局部反证，然 tar 的 gzip 时间戳/uid/gid/uname/mtime 与 deb changelog 当前时间仍使「内容同而哈希异」恒真，是否立项可复现构建需裁定。 |
| INS-18 | 确认 | 低 | 否 | S | 现有可钉 | `deliver.materialize` 不校验 `item.name`（含 `../`/绝对路径可写出 staging、重名后者覆盖前者且 `write_sums` 按名建 dict 静默合并），`commit_staging_dir` 的 lexists→replace 有 TOCTOU 窗口，`make_dir` 的 exist_ok 与拒绝覆盖口径相悖仅测试在用；调用方均传内部常量名故低。 |
| INS-19 | 确认 | 低 | 是 | S | 现有可钉 | `version_resolver.py` 的 `--get/--check-tag` 缺值 `argv[index+1]` 抛 IndexError、未知参数被忽略照常打印 export 行，`VERSION_RE` 放行前导零与两位数修订号（注释明示只做下限校验、属局部反证），`--version` 可覆盖真相源仅格式校验，`release.py` 重复调用使 try 的 FAIL 分支不可达；版本真相源未被绕过故由中降低，修订号规则 vs 放宽需裁定。 |
| INS-20 | 确认 | 低 | 否 | S | 需新建 | `manifest.refresh_dist_manifest` 工具缺失静默 return、rc 非零只 warn 且 post_check 不验，`refresh_build_info` 每次追加「# pack.py 附加记录」段不去重且 `write_text` 未钉 `newline="\n"`，Windows 上写 CRLF 与 hashing 的 LF 纪律不一致，清单可过期/叠段而打包照常成功。 |
| INS-21 | 确认 | 低 | 否 | S | 现有可钉 | deb 图标逐尺寸缺失即 continue、SVG 缺失也静默（AppImage 缺 256 图标却 die），`perms.normalize_tree` 把非 ELF 文件全压 644 剥掉 bundle 内脚本执行位靠调用方逐个恢复，deb/snap 描述仍写已取消的 system 模式、copyright 写 All rights reserved 与 GPL-3.0 相悖、portable README 的 modprobe 无 index=2。 |
| INS-22 | 确认 | 低 | 否 | S | 需新建 | flatpak 清单装 `org.auradsp.AuraDSP.desktop/.png` 而 desktop 内 `Icon=auradsp` 不改名引用、依赖仓内不存在的 `bundle/` 与 `desktop/` 且无 projectM 校验，snap organize 丢 defaults/build-info、version 写死 0.1.0 且注释称 CI 注入但无接线、snap README 与 yaml 的 command/plugs 不符，`shared/README` 描述不存在的 assets/license/metadata 子目录；均为预留面故低。 |
| INS-23 | 确认 | 低 | 否 | S | 现有可钉 | 全仓 grep 证 `modes.resolve_tiers` 仅测试调用而生产走 `release_plan.normalize_tiers` 的另一份实现，`bundle.default_packs_dir`/`version.pubspec_version`/`deliver.make_dir` 无生产调用，`naming.py:45` 注释还指向 resolve_tiers 为门禁来源与实际执行点不符，是改错地方的维护陷阱。 |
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
| INS-38 | 确认 | 中 | 是 | S | 无 | `install_vaio.ps1:284-289` 包删除失败只写日志、结尾无条件 exit 0，调用方按退出码判成败即假成功；另一面 :148 在分发前先 Test-DriverFiles，随包文件缺失时 exit 4、连不依赖随包文件的枚举删包卸载都走不了；新增失败退出码需同步向导/App 判读，故需裁定。 【2026-12-28 订正与处置：本行「需裁定＝是」与 INS.md 的「否」矛盾，以「否」为准——新增退出码只是同步调用方判读（App 卸载侧按码给文案；向导回滚路径对非零码本就记 warning），不涉及产品口径。条目已修，见 INS.md 的 INS-38 标注】 |
| INS-39 | 确认 | 中 | 否 | M | 无 | `install_vaio.ps1:118,198` devcon 判读靠英文 `reboot`/`Drivers installed successfully` 字符串（pnputil 已双语、devcon 未做；devcon 输出在中文系统是否本地化本机无法实测，该子项存疑），`Get-VaioDevices`（:90）无 -PresentOnly 幽灵设备计数污染 status/259/卸载残留判读，`Get-TestSigning`（:59-62）不查 bcdedit 退出码、查询失败报 False，三者中后两者已足以确认。 |
| INS-40 | 确认 | 中 | 否 | M | 需新建 | `signing.py:292` production PFX 路径把口令放进 signtool argv `/p`，同机进程列表可见，与 :29-30 注释自述的「口令走环境、绝不拼命令串」加固口径直接矛盾，且恰在真证书场景；修法需导入证书存储区改 /sha1 或登记暴露面。 |
| INS-41 | 确认 | 中 | 否 | S | 需新建 | `signing.py:187-196` 测试证书只按 Subject+私钥+未过期选最新到期者，不验 EKU/生效期/自签名；`resolve_signer_thumbprint` 无缓存，configure/导出/每产物签名各重查一次，并行打包时新证可使签名者与已钉 pin 分叉；`_run_ps` 60s 超时抛 TimeoutExpired 未被签名门的 RuntimeError 捕获（失败关闭、仅堆栈难看）。 |
| INS-42 | 确认 | 低 | 否 | S | 现有可钉 | 位置陈述属实：`cli.py:87-90` `_resolve_modes("")==[]`（已复现）主循环零产物仍「完成」rc=0，未知模式迟至 :194-197 逐个执行时才报；`--clean`（:78）无人消费，三处死导入属实；staging/verify+--sha256sums 时 produced 含目录、`hashing.merge_sha256sums` 对目录取哈希抛 IsADirectoryError；--zip-level 无范围校验。 |
| INS-43 | 确认 | 低 | 否 | M | 现有可钉 | `modes.py:149-157` payload/wizard/shell 全 bytes 驻留，`setup_image.py:91` assemble 直接 open(dest,'wb') 截断同名旧包顺序写、中途失败留同名坏包（verify/post_check 能抓，故低）；verify 对不存在路径在 :133 stat 抛堆栈而非返回 False，偏移异常时按尾块长度大读。 |
| INS-44 | 确认 | 低 | 否 | S | 无 | 文档漂移属实：driver README.txt 退出码表只到 7、脚本已用 8，目录清单列 .cer 为常备件且漏 APO 四件/引擎 DLL；`installer/windows/pack.py` 与 `modes.py:113` 仍称 staging「根 ASIO」，与 payload.py 现行布局矛盾；`signing.py:9-10` 模块头仍称证书未配置时跳过，与新模式失败关闭相反。 |
| INS-45 | 确认 | 高 | 否 | S | 需新建 | bootstrapper.cpp:1129-1138 对 manifest 只 CopyFileW 无摘要（对照 resume_options:1155-1181 有 SHA256 复算），app.dart:370-386 读入不校验 installDir 与 uninstall.exe 所在目录关系，install_engine uninstall 全程以 manifest.installDir 为根执行 driver 脚本/枚举删文件（keepData=false 时清单外全删），同用户改清单即可借一次 UAC 删任意目录/提权执行预置脚本；修复为纯缺陷（installDir 本应恒等于卸载器目录），无需裁定。 |
| INS-46 | 确认 | 高 | 否 | M | 需新建 | _cleanupApo（install_engine.dart:1043-1064）、卸载 ASIO/VAIO（1299-1344）直接执行/加载 installDir 内现有 apo_config.exe/install_vaio.ps1/auraasio_driver.dll，全程不与 manifest.files 的 sha256 比对，覆盖升级在解压前即调用（520-522）；每用户安装目录同用户可写，替换任一文件即提权执行，现有警告降级口径可沿用验真失败跳过。 |
| INS-47 | 确认 | 高 | 否 | S | 需新建 | 备份循环 install_engine.dart:542-571 对旧清单 f.path 裸 p.join 读/写，未过同文件已有的 _withinDir 守卫（1023-1026，删除/回滚路径都过了）；f.path 含 `..\` 或绝对路径时提权向导可读安装目录外文件并写到受保护 session 外，篡改旧清单即可触发。 |
| INS-48 | 确认 | 中 | 是 | M | 需新建 | CreateProtectedSession（bootstrapper.cpp:651-668）确为 CreateDirectoryW(nullptr) 后再 SetNamedSecurityInfoW，%TEMP% 下窗口真实存在且 junction 抢占会让 ApplyProtectedDacl 改目标 owner/DACL 后才失败关闭；但随机名 128 位、窗口毫秒级且需同用户进程紧轮询枚举抢占，实际可利用性低，故由高降中；父目录选址（回 ProgramData vs 创建即带 DACL）属架构取舍需裁定。 |
| INS-49 | 确认 | 中 | 是 | S | 需新建 | CMakeLists.txt:16-27 OFF 时无任何 WARNING，bootstrapper.cpp:262-265 VerifyTrustedPublisher 直接 return true，packkit installer_build.py:43 非 verify 即传 OFF；提权 resume 只剩调用方自带摘要、对被替换 Setup 本体无发布者锚，属签名默认/发行口径取舍需裁定。 |
| INS-50 | 确认 | 中 | 否 | S | 需新建 | powershell.exe 三处 workingDirectory=installDir\driver（install_engine.dart:655-663、897-906、1330-1339）且裸名走 CreateProcess 搜索序，driver 目录预置 powershell.exe（解压不清理未知文件）即被提权向导优先执行；sc/taskkill/reg/notepad/control 同为裸名（1125、1244、win32.dart:565/573/599、app.dart:341/796），与同文件 SystemRoot 绝对路径口径（win32.dart:392-393、439-441）不一致。 |
| INS-51 | 确认 | 中 | 是 | M | 需新建 | bootstrapper.cpp:1204-1216 resume 等待后不读 GetExitCodeProcess 恒 return 0、非 resume 立即 return 0；向导 silent 成功/失败都 _closeWindow 退出码 0（app.dart:685、767），引擎前置抛错走 _showError（152-161）silent 下挂错误页无人值守，QuietUninstallString（install_engine.dart:440）无从区分成败/降级，退出码表属行为契约需裁定。 |
| INS-52 | 确认 | 中 | 否 | M | 需新建 | _finishAndClose（app.dart:784-799）提权向导 Process.start(detached) 直接启动 auradsp_app.exe 与 control，子进程继承管理员令牌，_launchApp 默认 true（app.dart:92）使主应用以管理员身份写配置/扫插件、污染用户数据属主；notepad（341）同理。 |
| INS-53 | 确认 | 中 | 否 | S | 需新建 | nativeProcessPaths（win32.dart:503-509）EnumProcesses 缓冲固定 4096、count=min 截断无扩容重试，进程数超限时守卫进程落截断区则 guardedPids 静默返回空、覆盖安装撞占用或卸载删不掉且无提示；注入枚举测试只覆盖 ownedProcessPids 过滤，未覆盖超限。 |
| INS-54 | 确认 | 低 | 否 | S | 现有可钉 | _isAllowedInheritanceFlags（win32.dart:99-112）确放行 ID 与空标志、C++ 侧拒绝 INHERITED_ACE（bootstrapper.cpp:415-423），但实际目录恒由 bootstrapper 以 OICI 创建、且 session 目录本身 BA/SY-only 时子项 DACL 不构成可达面，owner 解析异常形态也只会 fail-closed，故为双实现漂移卫生问题由中降低；hasProtectedDirectorySecurity 为公开函数可直接构造属性单测。 |
| INS-55 | 确认 | 中 | 否 | M | 现有可钉 | _preflightPayload（payload.dart:287-300）逐条目 entry.readBytes() 整份入内存算 SHA 且大小检查在读后，extractPayload（327-330）再 decodeStream 一遍，与同文件流式摘要治理口径（382-386）矛盾；大 DLL/资源条目造成内存峰值与双倍解码，extractPayload 已有单测接缝。 |
| INS-56 | 确认 | 中 | 否 | S | 需新建 | apo_config（install_engine.dart:1054-1064）、sc.exe（1125-1137）、VAIO 卸载脚本（1330-1344）均 Process.run().timeout 只放弃等待不杀进程，超时孤儿与后续步骤竞态（sc stop 迟到完成甚至可把已 start 的 Audiosrv 再停掉）；安装侧已有 runProcessWithTimeout 杀进程树（227-270）未对齐到这三处。 |
| INS-57 | 确认 | 中 | 否 | S | 现有可钉 | parseRegQuery 丢类型、reg query 的 REG_DWORD 输出为 0x 十六进制（测试夹具 wizard_logic_test.dart:445 亦为 0x1），restoreTypedValues（install_engine.dart:413-423）int.tryParse 十进制得 null 回退字符串，registryWriteValues 以 REG_SZ 写回，覆盖升级回滚后 EstimatedSize/NoModify/NoRepair 及 REG_EXPAND_SZ 类型被静默改错。 |
| INS-58 | 确认 | 中 | 否 | S | 需新建 | autostartWritten/registryWritten 在 registryWriteValues 返回值被忽略时恒置 true（install_engine.dart:742-747、805-822），全新安装无写前快照，写失败后回滚 deleteRunValue/整键删除会删掉用户此前手动设置的 Run\AuraDSP 等原有值；rollbackPlan 纯函数已有测试但标记置位在引擎内联、无接缝。 |
| INS-59 | 确认 | 中 | 否 | S | 现有可钉 | buildCleanupScript（cleanup_policy.dart:22-27）对 leftover 一律 Remove-Item -Force 无 -Recurse，目录型 leftover（install_engine.dart:1486-1489 数据根整删失败入列）在隐藏 PowerShell（spawnHiddenCleanup 无 -NonInteractive，win32.dart:390-406）触发确认提示无限挂起；app.dart:810 条件使提权且 session 为空时 leftover 被静默丢弃。 |
| INS-60 | 确认 | 中 | 否 | M | 需新建 | validateProtectedSession（args.dart:71-74）elevated 标志缺失即直接返回、不认令牌，setupExe 也不校验位于 protectedSession 内，右键以管理员运行提取出的向导可绕过 bootstrapper 发布者验签被任意 --setup-exe/摘要驱动（摘要与 wizard_manifest 仅自洽）；main.dart:15 校验抛错未捕获、无用户可见说明。虽需用户主动提权未知 exe 不构成跨界，但属提权入口安全面收紧。 |
| INS-61 | 存疑 | 中 | 否 | S | 需新建 | 安装目录枚举只处理 File（install_engine.dart:1440-1442）、_pruneEmptyDirs 只删 Directory（1541-1561），链接实体不清理一节源码确凿；但数据根 junction 被 Directory.delete(recursive:true)（1482-1490）跟随删除目标内容一节取决于 Dart/Windows 对 reparse 的 delete/list 语义，本机 Linux 无法实测、仓内无 Windows 集成测试证据，缺真机 junction 复现后才能定确认与定级。 |
| INS-62 | 确认 | 中 | 否 | M | 现有可钉 | extractPayload 只做词法归一+isWithin（payload.dart:354-368），target.parent.create 与写文件均跟随已有 junction/symlink，安装目录预置 driver\ 等子目录 junction 指向系统目录时提权解压即写到目录外覆盖同名文件；备份/恢复写（install_engine.dart:555-558、1188-1197）同理，extractPayload 已有路径穿越单测可扩展链接用例。 |
| INS-63 | 确认 | 低 | 否 | S | 需新建 | isElevated（win32.dart:25-46）OpenProcessToken 成功后从不 CloseHandle，且在 build 路径被调用（app.dart:1244）句柄持续累积；registryWriteValues（316-372）非 String/int 值静默跳过且 ok 保持 true、int 超 32 位被 Uint32 截断、forEach 抛错时 hKey 不关闭。 |
| INS-64 | 确认 | 低 | 否 | S | 现有可钉 | kGuardedImages（win32.dart:445-449）全仓零引用、parseProcessPaths（452-465）仅单测引用，文件头注释仍称 tasklist/taskkill（:2）、ownedProcessPids 注释仍称 Win32_Process.ExecutablePath（467-471），而生产守卫实为原生枚举+路径属安装目录即强杀，死代码保留旧心智模型易误导维护。 |
| INS-65 | 确认 | 低 | 否 | S | 无 | flutter_window.cpp:64-67 WM_FONTCHANGE 未判 flutter_controller_ 为空（OnDestroy 已置空，42-48）；main.cpp:84 GetMessage 返回 -1 时 while 为真忙循环；单实例互斥体固定名默认 DACL 且无 Global\ 前缀（main.cpp:45），同会话可预创建抢占、多会话可双开向导写同一安装目录。 |
| INS-66 | 确认 | 低 | 否 | S | 现有可钉 | bootstrapper.rc FILEVERSION 与 bootstrapper.manifest assemblyIdentity 恒 0.1.0.0、与发行版本无联动；models.dart InstallOptions/InstallManifest.fromJson 多处 as 强转抛 TypeError 而非 FormatException；normalizeInstallDir（update_policy.dart:17-30）对相对路径只补 AuraDSP 尾段不绝对化/不拦截，清单存相对路径后卸载语义随 cwd 漂移；normalizeInstallDir 已有单测组可扩展。 |
| INS-67 | 确认 | 中 | 否 | S | 现有可钉 | `artifacts.validate_files` 未知交付名 `continue`、空集实测返回 `[]`，`AndroidPlan.post_check` 直接以其判失败；反证仅部分成立——正常流文件来自 `collect→materialize`（缺件 die、名由 naming 给）且 pack cli 先 `validate_sources`，故非高，但命名漂移时整门静默假绿。 |
| INS-68 | 确认 | 中 | 否 | S | 现有可钉 | `signing.verify_apk/verify_aab` 只认 rc=0（AAB 另查 unsigned 字样），DN/摘要为空仍 `ok=True`，`describe` 称「正式签名 正式证书」；`find_apksigner` jar 在场无 java 直接返回 None 不回退 PATH；真实工具 rc=0 本即验过、debug 又按裁定只警告，故中非高。 |
| INS-69 | 误报 | 低 | 否 | S | 现有可钉 | 核心指控被分区外守卫中和：`test/smoke/smoke_android_installer_contract.py:266-269` 以字面量逐一断言三库（含 `libauradsp_projectm_bridge.so`）∈`REQUIRED_LIBS`，且该 smoke 已登记 `test/runner.py`；残余仅 KSU 条目除 `files/libauradsp_effect.so` 外无字面量全表，属低。 |
| INS-70 | 误报 | 低 | 否 | S | 现有可钉 | CI 假绿不成立：`windows-installer.yml` 在提权步之前已跑 flutter analyze/test/build 与 cmake 构建引导壳，缺任一工具 workflow 先红，SKIP 分支在 CI 不可达；残余仅本地非 Windows/缺工具整套 SKIP 与 native/Dart 耦合，属低。 |
| INS-71 | 确认 | 中 | 否 | S | 现有可钉 | `check_ksu_zip` 版本比对写成 `if version and version != expected`（code 同），module.prop 缺 version/versionCode 时放行，与模块头契约相反；源 prop 由 `read_module_prop` 守缺键，但 zip 内 prop 无此守卫。 |
| INS-72 | 确认 | 中 | 否 | M | 现有可钉 | harness 的 `existing-bad-owner`/`existing-extra-ace` 分支全仓仅定义处出现、`run_case` 只传过 reparse 两模式，`TestWinVerifyTrust` 恒 `ERROR_SUCCESS` 且指纹恒等于 trusted 头；Dart 探针的 extra-ACE 用例只覆盖 Dart 侧 SDDL，不救 native 预置坏 ACL/错发布者面。 |
| INS-73 | 确认 | 中 | 否 | S | 现有可钉 | `deploy.resolve_apk` 写死 `AuraDSP-v0.1.0-android-{abi}.apk`，版本升级后 split 永不命中、回落 glob 按 mtime 取 universal/任意 apk，旧包在场可静默装错；测试夹具全为 v0.1.0 掩盖之。 |
| INS-74 | 确认 | 中 | 否 | S | 现有可钉 | `test_driver_signature_gate` 只测非 Windows 失败关闭、warn-only、缺 .cat、单 cat Valid；实现 `check_driver_payload_signed` 的多 cat 逐验、非 Valid 须 .cer 背书指纹一致等分支零用例（该分支本身另有 INS-28 的实现问题）。 |
| INS-75 | 确认 | 中 | 否 | S | 现有可钉 | 实测 ELF64 phentsize=8、PT_LOAD 且文件截断时 `elf_load_alignments` 抛 `struct.error`（文件够长则读垃圾 align），`_check_elf_entry` 只捕获 ValueError/KeyError/BadZipFile，畸形 .so 使校验 traceback 崩而非报 problem（失败关闭，故非高）。 |
| INS-76 | 确认 | 中 | 否 | S | 现有可钉 | `check_aab` 只查 missing ABI、不查 extra 且 `_check_libs` 只验期望 ABI，与 `check_apk` 不一致；`build.gradle.kts` abiFilters 已锁两发行 ABI，故无需裁定、纯校验口径补齐。 |
| INS-77 | 确认 | 中 | 是 | M | 现有可钉 | 全仓 grep：`test_android_deploy_unit.py` 不在任何 workflow/runner，仅 README 手跑说明；`main` 解锁失败后被后续动作退出码覆盖、`cmd_list_devices` 不看 adb rc 恒 0、module_id 解析失败回退 `auradsp_jdsp` 三处均无测试钉口径，退出码/回退语义需裁定。 |
| INS-78 | 确认 | 中 | 否 | M | 现有可钉 | `cmd_unlock` stdin 未解锁即整套 plan 以 argv 重跑（凭据进本机进程列表、第二次尝试），state=unknown 也直接注入；unknown 注入已是 smoke R13 明示口径、回退有告警，故不需再裁定，缺的是假 Adb 行为用例。 |
| INS-79 | 确认 | 中 | 否 | S | 现有可钉 | 比登记更实：`Adb.run` 只返回 stdout，adb get-state 的 `error: device '…' not found` 走 stderr 永不进入 `_offline_evidence`，其认的 `device not found` 子串亦不匹配真实格式；无 boot id 基线时断连证据只能靠 boot_completed 清零兜底。 |
| INS-80 | 确认 | 低 | 否 | S | 现有可钉 | fixture 头称平台无关，实则 staging/portable 经 `apply_defaults(strict=True)` 需 PATH 有 flutter，`read_zip` 无存在性守卫使一处失败级联吞掉后半套、产物名多处硬编码 v0.1.0；CI 已先装 flutter 且失败时整体非零（非假绿），故低。 |
| INS-81 | 确认 | 中 | 否 | S | 现有可钉 | `test_delivery` 标题四件实际只测 setup/driver/portable 三件、`write_sums` 只数 3 行不断言摘要值，`test_hashing`/Android SHA256SUMS 期望取自被测 `sha256_file` 自引用，全分区无已知向量钉哈希。 |
| INS-82 | 确认 | 中 | 是 | S | 现有可钉 | Android cli `--what-if` 打印门禁后无条件 `return 0`（KSU require 缺 HAL 时 FAIL 仍 rc=0，编排 what-if 拿不到失败信号）；正常路径先 `copy_artifacts` 后 `_signature_report`，验签失败留「新产物+旧清单」半成品；what-if 语义需裁定。 |
| INS-83 | 确认 | 中 | 否 | S | 现有可钉 | wizard 原生枚举用例只断言 Map 形态与不存在目录 owned 为空，`nativeProcessPaths()` 恒空表也全过（注入式 guardedPids 逻辑另有覆盖）；INS-9 用例非 Windows 直接 `return` 记 PASS 而非 `skip:`。 |
| INS-84 | 确认 | 中 | 否 | S | 现有可钉 | 夹具 prop version=`v0.5.8` 使源名成 `AuaraDSP_Engine_vv0.5.8.zip` 并注释「与实现一致」，真实 `module.prop` 为 `version=0.1.0`、真实产物 `AuaraDSP_Engine_v0.1.0.zip`（build_module.py 同口径）从未被字面量断言，测试钉的是假契约。 |
| INS-85 | 确认 | 低 | 否 | S | 现有可钉 | `installer_configure_args` 测试用裸 `mock.Mock`（新读属性自动造真值）、`test_version` 期望与被测同源派生、`test_signer_thumbprint_failures` 只查 PS 串不含口令不查 `extra_env` 接线，均为维护陷阱级假绿。 |
| INS-86 | 确认 | 低 | 否 | S | 现有可钉 | `run_case` 靠补 `-` 对齐 argv，常规用例 argv[7]=`-`（root_mode 非 new）、argv[8] 恒存在使 `g_replace_after_verify` 恒真；Dart 探针写入仓库 `wizard/test/_task3_elevation_integrity_test.dart` 再删，并行/被杀时污染工作树。 |
| INS-87 | 确认 | 低 | 否 | S | 现有可钉 | 四个 Python 单测 main 均顺序直跑无 per-test try/except，一处异常 traceback 终止且 FAILURES 不汇总（`test_release_atomic` 已有正确范式未推广）。 |
| INS-88 | 确认 | 低 | 否 | S | 现有可钉 | `perf_widgets_test` 文件头明示只断言存活（有意口径），但第二用例直接改全局 `auroraFrozen.value` 无 addTearDown 复位，中途失败/顺序变化即跨用例污染。 |
| INS-89 | 确认 | 低 | 否 | S | 现有可钉 | 02:89-91 与 custom README:14 称 Per-User 免 UAC 且未写条件，但 `models.dart:8-9` asio/vaio 默认 true、`install_engine.dart:26-27` 任一勾选即提权，默认安装必弹 UAC；且 windows README:76 §6 只写 allUsers/VAIO、漏 ASIO，同错——纯预期误导、无危险后果，故由高降低（wizard_logic_test 已钉 installNeedsElevation）。 |
| INS-90 | 确认 | 中 | 否 | S | 需新建 | `--allow-unsigned-driver` 在 cli.py:53-55/modes.py:53/payload.py:41-42 可把 driver/portable/setup 签名门降级为警告，07:127-128 却只登记 staging 降级、07:133-134 称 .cat 必须 Valid，而 signing.py:119-136 实际允许非 Valid+随包 .cer 背书且不设 signer_thumb；help 自注「发行严禁」只部分缓解，门禁口径假绿属安全面，故中。 |
| INS-91 | 确认 | 低 | 否 | S | 现有可钉 | 01:71 源产物 `AuaraDSP_Engine_v{版本}.zip`（artifacts.py:196、build_module.py:134）与 01:93/109、04:20、android README:40 交付名 `AuraDSP-KSU-…` 并存且未解释改名点，deploy.py:170 只 glob 后者、手工源产物不带 --zip 找不到；Auara 拼写已由 docs/10 版本双线规范:20 与 build_module 头注释定型，补关系说明是纯订正、无需裁定。 |
| INS-92 | 确认 | 低 | 否 | S | 现有可钉 | 04:11/16-20 与 installer README:70/80-83 写 `dist/` 根，04:50、android README:30 与 cli.py:33-34 默认 `dist/android/`、release 归集 deliver-rNN，三口径并存照前者找包扑空；仅落点误导，故低。 |
| INS-93 | 确认 | 中 | 是 | M | 需新建 | 01:162「后续」限定只缓解矩阵时态：ci.yml 实为 11 个 gate/build/smoke 等 job、无 package-*/release-publish、installer/macos 仅 README 无 pack.sh，01:168 仍把 J9 写成打包行、01:172-176 门禁写「必须强制」；更重的是 03:23/05:48 规约 Ubuntu 22.04/glibc 2.35 而 CI 全 ubuntu-latest、deb.py:70 Depends 写 libc6>=2.35，基线无强制可产出在 22.04 装上跑不起的包——是否强制基线属发行架构裁定。 |
| INS-94 | 确认 | 低 | 否 | S | 现有可钉 | 02:150-162 与 architecture.md:7-14 仍写宿主壳含 UI、payload.zst 入 RT_RCDATA、合并 exe Authenticode 防 SmartScreen，实际 setup_image.py:5-11 为 bootstrapper+ZIP-W stored+ZIP-P deflate+80B 尾块 overlay、cli.py:71-72 签名默认 unsigned；custom README:29 标 architecture 为「概念层」只部分缓解，02 §5 无此横幅，排查走错路但不直接致发行错误，故低。 |
| INS-95 | 确认 | 中 | 否 | S | 现有可钉 | portable README:7-15「必须包含」清单列 auravaio/auraasio/auravm 三桥+portable.dat+cnativeapi.dll，02:98-108/137、custom README:10、architecture:25/38/62 同用旧名，而规范名已是 auraasio_driver.dll（toolchain.py:21、windows README:39）、全仓无 portable.dat 实现、清单漏发行必需的 projectM 桥对（projectm.py:27-28）；照必含清单抽验会误报缺件且漏验真件，直接削弱发行抽验，故中。 |
| INS-96 | 确认 | 低 | 否 | S | 现有可钉 | 分区文档（06:74-79、windows README:76-78）只述 --auto-start/三选一降级，bootstrapper.cpp:944-967/1037/1143-1182 的 --elevated-resume 须提权、payload 与 resume_options 双 SHA256 钉定、缺失/不符失败关闭及 VerifyTrustedPublisher 均未登记；但 06 为 2026-11-06 历史轮次记录、三选一指 UAC 拒绝（resume 前）与完整性失败关闭是不同阶段、协议在 docs/20 与 docs/40 有登记，故仅文档缺口降为低。 |
| INS-97 | 确认 | 中 | 否 | S | 需新建 | windows README:30-38 只给命令、07:170-177 编排步骤无哈希比对，均未写改向导须 --build-installer 并比对向导 app.so 哈希、pack 输入是 staging、打包后抽验包内 app.so、四件与上轮比哈希；release_plan.py:162 编排强制 --build-installer 只保编排路径，直调 pack（cli.py:65 可选、缺省复用旧向导）正是 r56 旧向导事故路径，纪律缺文档防线可致发行错误，故中。 |
| INS-98 | 确认 | 低 | 否 | S | 现有可钉 | 01:85 deb 带 _{BUILD} 与 01:105、naming.py:105 无 BUILD 自相矛盾，01:87 flatpak 带 -{VERSION} 与 installer README:78、flatpak yml:12 注释无版本名不符，installer README:84 macOS `-macOS.dmg` 与 01:94/04:72/macos README:9 `-macOS-Universal.dmg` 不符，README:72-84 矩阵缺 Windows driver zip、Linux driver deb/tar.gz 与三件总则对不上；纯命名表漂移，故低（naming 单测已钉真相）。 |
| INS-99 | 确认 | 低 | 否 | S | 需新建 | shared/README:7-17 描述 assets/license/metadata 目录，实际 installer/shared 仅 README+version_resolver.py（installer README:26-30 目录树同错）；linux deb/appimage/driver/portable README 分别称 build_*.sh「由 ../pack.sh 调用」，而 pack.sh:2-6 明示转发 pack.py→packkit、旧 .sh 未被调用，deb README:3 还称输入 dist/AuraDSP-Linux-x64/、appimage README:28-40 树形自相矛盾；照文档改旧脚本不生效，属维护陷阱但影响限文档面，故低。 |
| INS-100 | 确认 | 低 | 否 | S | 现有可钉 | 02:122/131 示例 DisplayVersion=0.1.0.1、URLInfoAbout=github.com/AuraDSP/AuraDSP，而 install_engine.dart:428-444 代码注释明示 S4 裁定 DisplayVersion 用发行版 0.1.0、URL 为 github.com/li589/AuraDSP；纯示例过期，故低（wizard_logic_test:514 已钉 uninstallValues）。 |
| INS-101 | 确认 | 低 | 否 | S | 无 | 05:56/102-111 与 02:178-182 仍写正式安装包未落地、只能预发布、阶段 W/C 未勾选，05:80 称 CI 八 job，与 installer README:7 已落地、ci.yml 11 job、01:175 十一 job 矛盾，installer README:20-25/125-131 目录与导航漏列 06 号文档；05/02 为历史规划但无状态横幅，读者易误判 Setup 不存在，故低。 |
| INS-102 | 确认 | 低 | 否 | S | 无 | snap README:23-31 写 command usr/bin/auradsp_app、extensions gnome、network/removable-media plugs，snapcraft.yaml:24-33 实为 bin/auradsp、无 extensions、plugs 含 desktop/wayland/x11/home 无 network；03:138-145 flatpak finish-args 还漏 yml:26/29-31 的 --device=dri 与 own-name/talk-name（03 snap plugs 与 yaml 一致）；两者均为预留清单，影响限误导维护，故低。 |
