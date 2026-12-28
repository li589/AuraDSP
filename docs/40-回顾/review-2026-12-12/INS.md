# INS 分区审查登记：installer/ 全部手写源文件

- 仓库 HEAD：`f40a7451`（feature/linux）；只读审查，未修改仓库。近期 62 提交改动文件已重点核对接缝/提权/安全面。
- 问题总数：**102 条（高 20 / 中 59 / 低 23）**；子分区原始登记 107 条，同根因合并 5 条（E-01→A-03、E-02→A-05、E-03→B-06、B-19→A-10、E-09→A-19，证据保留在合并条内），A-05/A-19 合并后严重度上调。
- 覆盖：A 48 文件/3990 行、B 15/2287、C 34/8062、D 22/7524、E 23/2284（README 在 A/E 间有重叠计数）；分区手写源总量约 21.4k 行（不含 docs/arb）+ docs 2284 行。跳过：__pycache__/build/.dart_tool/gen-l10n 产物、generated_*、二进制图标。
- 最重要：INS-01 Linux 发布编排必崩；签名默认降级 unsigned（B-01）与 .cat 门放行 HashMismatch（B-05）；提权卸载清单无钉定（C-01）等提权链三高。

### INS-01 [高] Linux 发布编排必崩：run_pack 签名未跟上 release_api 新增参数（原 A-01）
- 位置：installer/release.py:344-347；installer/packkit/release_api.py:65-69；installer/packkit/linux/release_plan.py:151-153
- 类别：契约一致性
- 证据：近期改动给 `PlatformPlan.run_pack` 加了 `signature_mode` / `setup_signature_check` 两个关键字参数，`release.py` 对所有平台无条件转发；Windows 实现已同步，`LinuxPlan.run_pack(self, tier, modes, out_dir, what_if, sign=False, cert_thumbprint=None)` 没有这两个参数。实测（`python3 -B` 直接调用）抛 `TypeError: LinuxPlan.run_pack() got an unexpected keyword argument 'signature_mode'`。分区外同型：`packkit/android/release_plan.py:139-141` 亦未同步（供对应分区/汇总核对）。
- 影响：`release.py --platform linux` 任何真打包与 `--dry-run` 都在打包第一步崩溃（--plan 不受影响）；Linux 四件交付编排当前不可用。现有测试未覆盖「经 release.py 调用 LinuxPlan.run_pack」这一接缝（test_packkit_linux_unit 只测计划面），故 CI 未抓。
- 建议：Linux（及 Android）`run_pack` 补齐两参数并对非 None 值 die（与现有 `--sign` 拒绝口径一致，避免 `--signature-mode production` 在 Linux 上被静默忽略）；补一条以 release.py 实际调用形状驱动各平台 plan 的契约测试（可用 what_if + mock subprocess）。
- 需裁定：否

### INS-02 [高] 旧 shell 打包脚本仍是可执行入口，绕过 projectM 缺桥拒包与 AppImage 原子 rename（原 A-02）
- 位置：installer/linux/appimage/build_appimage.sh:21-24,68-73；installer/linux/deb/build_deb.sh:21-24；installer/linux/portable/build_portable.sh:13-16,36-38；installer/linux/driver/build_driver_deb.sh（全文）；installer/linux/appimage/README.md:23；installer/linux/deb/README.md:32；installer/linux/driver/README.md:29；installer/linux/portable/README.md:7
- 类别：契约一致性
- 证据：四支 `build_*.sh` 是收编前的完整实现，与 `packkit/linux/*.py` 双份并存。它们只校验旧四件（auradsp_app/引擎/双宿主），不查 `lib/auradsp_projectm_bridge.so` 与 `lib/libprojectM-4.so.4`——违反 PM-NORM-1「发行必需、缺桥拒包」；不做资源合并、默认层、build-info 清单；权限规范化仍靠 `file | grep ELF`（perms.py 头注释已定罪的失败模式：缺 file 时全 chmod 644 且 rc=0）；`build_appimage.sh:72` 直接把 appimagetool 输出写到目标 AppImage 路径，就地覆盖、非临时文件+原子 rename（运行中 FUSE 挂载会 ETXTBSY，正是 appimage.py:177-191 已修的问题）。各子目录 README 仍写「实现：build_*.sh（由 ../pack.sh 调用）」，与现状（pack.sh 转发 pack.py→packkit）不符，会把人引向旧入口。全仓 grep 显示除 README/docs 外无代码调用这四支脚本。
- 影响：任何人按子目录 README 手工跑旧脚本，即产出缺 projectM 门禁、缺默认层/资源档位的「同名」发行包，且哈希与正式包不同、无从分辨；驱动包一支甚至比 Python 版更新（见 A-03），双份实现已实际漂移。
- 建议：删除四支旧脚本（或降为转发 pack.py 的薄壳），同步修正四个子目录 README 的实现指向；若保留作参考，至少文件头加「已退役、勿用于发行」并去掉可执行位。
- 需裁定：是（删 vs 保留参考形态）

### INS-03 [中] 驱动 deb 的 Python 实现漏 index=2、自检脚本漏卡号检查，且同版本修复无法经 apt 升级到达（原 A-03）
**【2026-12-28 工程部分已修：`driver_deb.py` 的 modprobe 配置补 `index=2`、自检脚本补卡号自检（卡号不是 2 判 MISS 并报实际卡号）；发布自检 `release_plan.post_check` 改为逐项核对生效配置（此前只查子串，漏 index 照样放行）；单测 `test_packkit_linux_unit` 增放行／拒绝／注释三例与脚本实跑四例（POSIX）。驱动包 Version 无修订号（同版本修复无法经 apt 升级到达）仍待裁定，见待处理列表 §1.3】**

- 位置：installer/packkit/linux/driver_deb.py:95-99,22-53,72-74,143-144；对照 installer/linux/driver/build_driver_deb.sh:19-33,48-55；installer/linux/driver/README.md:12-19
- 类别：正确性
- 证据：实际打包路径的 `MODPROBE_CONF` 是 `options snd-aloop enable=1`，缺 `index=2`；而 driver README、旧 shell、App 三语 l10n 提示均为 `index=2 enable=1`，README 明言「本包必须一致……2026-11-02 裁定；本包四天后新增时漏掉了 index」——修复只落进了旧 shell，没落进收编后的 Python。`CHECK_SCRIPT` 同样缺旧 shell 的卡号 WARN 段。另 control/changelog 的 Version 直接用 app 版本、无 Debian 修订号（主包是 `{version}-1`）：即便修好 index=2，只要 app 版本不变，包版本不变，已装用户 apt 不会升级、内容变更无从投递。
- 影响：开机加载的 Loopback 卡号随机器漂移（0/1/3…），用户按 App 提示填 `hw:2` 失配；`hw:Loopback` 按名可用，故非全灭。修复投递还被同版本问题卡住。
- 建议：MODPROBE_CONF 补 `index=2` 并同步自检脚本卡号段；驱动包引入独立修订号（如 `{version}-2` 起或独立版本线），使配置修复可升级；加一条断言 modprobe conf 内容的单元测试防再漂移。
- 需裁定：是（驱动包版本策略）
- 合并证据（原 E-01「Linux 驱动包 index=2 固定卡号在 packkit 实现中丢失，文档与实际产物相反」）：
  - 位置：installer/linux/driver/README.md:12-23 + installer/packkit/linux/driver_deb.py:94-99（旧脚本 installer/linux/driver/build_driver_deb.sh:32 仍为 index=2）
  - 类别：契约一致性
  - 证据：README 明言 modprobe.d 必须 `options snd-aloop index=2 enable=1`、与 App 三语提示一致、否则照提示填 hw:2 失配；packkit 现行 MODPROBE_CONF 只有 `enable=1`，postinst 亦无参 modprobe。03 §6 同样只写 enable=1，与 driver README 内部矛盾。影响：照文档验收会误判产物合格，实际开机卡号漂移。建议：以 driver README/App 提示为准修 packkit（或裁定废除 index=2 并同步三语+README），并加产物内容断言。需裁定：是（修代码还是改口径）

### INS-04 [中] 交付工作目录可复用旧产物，且无「四件哈希与上轮比对」代码执行点（原 A-04）
- 位置：installer/release.py:293-295,331-349,355-370；installer/packkit/deliver.py:74-92
- 类别：正确性
- 证据：`work_dir` 默认 `.release-rNN`，`mkdir(parents=True, exist_ok=True)` 复用既有目录；每档 `out_dir` 同样 exist_ok。打包后 `expected_artifacts` 只按命名推路径，`materialize` 只查 `is_file()`——不查 mtime 新鲜度、不查本次是否真产出。若某模式打包器 rc=0 却未产出（或只产出一部分），同名旧文件会被当作本轮产物归集，哈希清单照常生成且自洽。全文无与上一轮 deliver 的哈希比对——「打包四件哈希与上轮比对、相同即事故」这条铁律在本分区没有任何代码执行点，纯靠人工。
- 影响：同轮次重跑（正式目录未生成、staging 保留时最常见）、显式 `--work-dir` 复用、打包器静默缺产时，旧包冒充新包交付，且清单哈希「验证通过」。
- 建议：打包前清空或拒绝非空的档位 out_dir（或记录打包前文件集/mtime，打包后断言每件产物 mtime ≥ 本轮开始）；归集后与上一轮 deliver-r(N-1) 的 SHA256SUMS 比对，四件全同（或任一应变未变）即 die/强警告。
- 需裁定：否

### INS-05 [高] 发布编排无 main 分支/干净树门禁，git 探测失败还 fail-open 为 OK（原 A-05）
- 位置：installer/release.py:79-92,306-310,357-366
- 类别：契约一致性
- 证据：门禁表只有版本、git 头（dirty 仅 WARN）、平台门禁；不查当前分支是否为 main、不查 tag 与版本对应，dirty 也不阻塞真打包（只写进说明卡 `worktree_dirty: yes`）。`_git()` 不看 returncode：git 缺失返回 ""（注释称有意退化），但 rev-parse 失败（如不在仓库内）同样得到 head="unknown"、dirty=False，门禁显示 OK。`--publish` 未接线、投放靠手工，故编排产物与「正式发行件」之间没有代码级区分。
- 影响：在 feature 分支/脏树上跑出的 deliver-rNN 与正式件同形同名，手工投放时无任何拦截；与「正式版只从 main 构建」铁律的距离全靠操作者记忆。存疑：deliver 轮次本就包含测试交付，是否应把 main/干净设为硬门禁、还是加 `--release` 档位区分，需裁定——故标中不标高。
- 建议：至少 `_git` 失败时门禁 WARN/FAIL 而非 OK；正式发行口径（main + 干净 + tag 一致）做成显式开关或在说明卡/目录名上区分测试交付与发行交付。
- 需裁定：是
- 合并证据（原 E-02「「只从 main 发行、标签与 pubspec 一致、CI 十一 job 全绿」无任何代码门禁，release.py 在任意分支/脏树可打交付轮」）：
  - 位置：installer/docs/01_distribution_architecture.md:8-11,173-176；installer/README.md:7 + installer/release.py:122-160,278-380（无 branch/tag/CI 检查；_head 仅记录提交与脏度进说明卡）
  - 类别：契约一致性
  - 证据：release.py 参数面无 --tag，预检不查当前分支是否为 main、不查标签、不查 CI 状态；version_resolver 的 --check-tag 存在但打包链从不调用。文档把三者写成「发行门禁/必须强制」，操作者易以为工具已拦截。影响：feature 分支或未过 CI 的提交可产出与正式交付同形的 deliver-rNN。建议：文档明示「人工纪律、工具不强制」，或给 release.py 加 main/标签硬门（至少 --plan WARN）。需裁定：是

### INS-06 [中] --build 被构建前门禁挡住、--dry-run 要求现成 bundle，干净树两条路都走不通（原 A-06）
- 位置：installer/release.py:297,322-334；installer/packkit/linux/release_plan.py:83-86；installer/packkit/linux/cli.py:75-83；installer/packkit/linux/bundle.py:61-69
- 类别：正确性
- 证据：release.py 先 `plan.preflight()`，FAIL 且非 dry-run 即 die，之后才 `plan.prepare(args.build)`。Linux preflight 把 bundle 缺件列 FAIL——干净拉取（尚无 bundle）时 `--platform linux --build` 在构建开始前就被自己要构建的东西挡下。`--dry-run` 虽跳过门禁拦截，但 run_pack what-if 转调 pack.py --what-if，`staged_bundle` 在 what-if 分支前先 `check_bundle(bundle)`，bundle 不存在同样 die；cli.py 的 `--build --what-if` 还显式跳过构建。README 推荐的 `pack.sh --build` 直调路径不受影响，受影响的是编排层两条入口。
- 影响：新机器/CI 干净环境无法用编排层一键构建+打包，也无法用 dry-run 做资产探测；报错信息指向「bundle 缺件」而非真实原因，易误导排障。
- 建议：preflight 感知 build 意图（build 时 bundle/staging 缺件降 WARN 并注明将构建）；what-if 探测在 bundle 缺失时只报告缺件清单、不 die。
- 需裁定：否

### INS-07 [中] Linux 档位不校验取值：未知档位预检显示 OK、addons/none 预检文案说谎（原 A-07）
- 位置：installer/packkit/linux/release_plan.py:88-98,129-136,151-165；installer/packkit/resources.py:64-86,188-191
- 类别：错误处理
- 证据：`normalize_tiers` 只查数量不查取值，`--resources-tiers bogus` 一路通过计划打印，preflight 对未知档位 `required=()` 显示「core：bundle 自带，无需资源包」OK，直到 run_pack 转调 pack.py 才被 argparse choices 拒绝（且以子进程 traceback 形式）。`addons`/`none` 同样 required=() 显示 core 文案；addons 实际需要资源包（resources.py 对 addons 缺包会 die），预检却报 OK。Windows 侧 normalize 有白名单收敛，Linux 侧没有。
- 影响：预检表（--plan 的核心产出）对三类档位给出错误结论；错误发现点被推迟到打包中途。
- 建议：normalize_tiers 按 RESOURCE_TIERS 白名单校验并 die；preflight 按档位真实必需包表（full/light/addons）列门禁，none 单独文案。
- 需裁定：否

### INS-08 [中] Linux 预检不查 CPU 架构，aarch64 上会产出名为 amd64/x86_64 的包（原 A-08）
- 位置：installer/packkit/linux/release_plan.py:70-75；installer/packkit/naming.py:103-112；installer/packkit/linux/bundle.py:42-51
- 类别：平台条件
- 证据：preflight 平台门禁只查 `sys.platform == "linux"`，`platform.machine()` 仅拼进 OK 文案不参与判定；`check_bundle` 只查文件存在与主程序可执行位，不查 ELF e_machine。产物名却写死 `amd64` / `x86_64` / `Linux-x64`，deb control Architecture: amd64。
- 影响：在 aarch64 Linux（或 x86_64 bundle 混入异架构 .so）上全程绿灯，产出架构标注与内容不符的包，用户机上装不上/跑不起来才暴露。存疑：bundle 本身由 flutter linux x64 构建、异架构机上大概率先在构建步失败，故实际咬人面主要是「拿现成 bundle 在异架构机打包」与单件 .so 架构漂移。
- 建议：preflight 对 machine 非 x86_64 直接 FAIL；check_bundle 对必需件读 ELF 头校验 e_machine（x86_64 主件、i386 仅 plugin_host_x86）。
- 需裁定：否

### INS-09 [中] bundle 内绝对/逃逸符号链接原样进包，必需件校验还顺着链接放行（原 A-09）
- 位置：installer/packkit/linux/bundle.py:42-51,71-80；installer/packkit/linux/deb.py:147；installer/packkit/linux/appimage.py:131；installer/packkit/linux/portable.py:46-51；installer/packkit/linux/perms.py:66-80
- 类别：正确性
- 证据：`check_bundle` 用 `is_file()`（跟随链接）判必需件，`lib/libprojectM-4.so.4 -> /home/某人/build/.../libprojectM-4.so.4` 这类绝对链接能通过；随后 staged_bundle/deb/appimage 全部 `copytree(symlinks=True)`、portable 顶层 `copy2(follow_symlinks=False)`，链接原样进包；perms 对链接一律跳过。没有任何一处校验链接目标是否落在 bundle 内。libprojectM 的 soname 链接本是相对链接、应保留，但绝对/逃逸链接与之同等对待。
- 影响：sync 工具或手工拷贝一旦在 bundle 里留下绝对链接，发行包到用户机即断链（桥/引擎加载失败），且包内泄漏构建机路径；打包全程无警告。
- 建议：check_bundle 遍历 bundle 链接，拒绝绝对链接与 resolve 后逃逸 bundle 根的链接（相对内部链接放行）；必需件额外要求 resolve 后仍在 bundle 内。
- 需裁定：否

### INS-10 [中] projectM SDK 现存即盲信：vendor 更新后旧 SDK 静默进包，无来源/新鲜度校验（原 A-10）
- 位置：installer/packkit/linux/build.py:91-118；installer/packkit/paths.py:67-77
- 类别：契约一致性
- 证据：`_build_projectm` 仅当 `build/projectm-sdk/linux-x64/install/lib/libprojectM-4.so` 不存在时才自 vendor 构建；存在则只查头文件在位，桥直接对着它 configure。vendor/libprojectm 源码更新、SDK 由旧源码/异机拷贝而来、甚至被替换，都不会触发重编或报错——与 PM-NORM-1「三平台同源 vendor」之间缺一环：同源只保证首次构建。桥构建目录同样复用 CMakeCache，SDK 路径/编译器变更靠 cmake 自行察觉。打包侧 check_bundle 对桥与核心库也只查存在，不查版本/哈希。
- 影响：vendor 升级后 Linux 包可能长期带旧 libprojectM，与 Windows/Android 漂移且无任何信号；「四件哈希与上轮比对」也救不了（桥哈希不变恰是症状）。
- 建议：SDK 安装目录落一枚来源戳（vendor 源码树哈希或版本+构建参数），构建前比对、不符即重编；或无条件增量重跑 SDK 构建（cmake 增量本身便宜）并校验产物 soname 链接完整。
- 需裁定：否
- 合并证据（原 B-19「projectm.py 的 SDK 复用只看 .lib 存在，vendor 更新不重编、核心 DLL 缺失时半更新 staging」）：
  - 位置：installer/packkit/windows/projectm.py:57-99
  - 类别：正确性
  - 证据：`ensure_sdk` 见 `lib/projectM-4.lib` 即复用，不核 `bin/projectM-4.dll`、头文件与 vendor 源码版本，同源 vendor 铁律无版本印章，升级 vendor 后仍链旧 SDK 并落旧核心 DLL；lib 在而 dll 缺时一路走到 `stage` 的 `copy2` 才抛原始 `FileNotFoundError`，且桥 DLL 已先拷入 staging，形成新桥+旧/缺核心的半更新对。落盘核对只查存在，不比哈希（铁律「打包后抽验关键文件哈希」无落点），也不验 PE 架构。
  - 影响：projectM 版本漂移静默发生，或 staging 留下不匹配桥对被后续打包带走（与 B-07 叠加）。
  - 建议：SDK 印章记录 vendor 版本/源码哈希，不符重编；stage 前先验桥对齐全再成对拷贝并比对哈希。
  - 需裁定：否

### INS-11 [中] 资源包完整性对账可整段缺席，addons 缺底料不拒绝，user_data 隔离可被反斜杠绕过（原 A-11）
- 位置：installer/packkit/resources.py:64-86,138-161,188-209；installer/packkit/hashing.py:30-42
- 类别：安全
- 证据：三处同根（资源合并的完整性口径）：① `SHA256SUMS.txt` 不存在时 `expected_sums` 为空、逐包对账整段跳过，任意来源 zip 直接合并——docstring 写「存在时逐包比对」，但发行路径与便利路径不分，缺清单不降级也不警告；② `addons` 档 `resource_pack_paths` 对 core/full 缺失静默跳过、只剩 addon 也照常合并，与档位定义「core → full → addons」不符（light 有 validate、full 有空包 die，唯 addons 无）；③ `_extract_pack` 的 user_data 隔离只认正斜杠前缀 `user_data/`，条目名 `user_data\evil` 在 Windows 上落进同一目录不被拦截（越界检查 resolve 仍在 res_dir 内、放行）；`./user_data/` 同理。另 `read_sha256sums` 对格式坏行静默忽略、重名后行覆盖，清单被截断时表现为「未登记」die 而非清单损坏提示（方向安全，仅可诊断性差）。
- 影响：资源包目录被污染/拷贝不全时，full/addons 包内容悄悄变样；user_data 隔离（防用户数据进发行包）在 Windows 构建机上可被构造条目绕过。资源包为自产、威胁模型有限，故中不标高。
- 建议：发行口径下 SHA256SUMS 缺失即 die（便利路径显式开关降级）；addons 校验 core/full 必备；条目名先统一 `\`→`/` 并剥 `./` 再做隔离与越界判定。
- 需裁定：是（清单缺失的降级口径）

### INS-12 [中] 默认层生成靠全局标记文件，并发打包互相踩踏；陈旧 manifest 可冒充生成成功（原 A-12）
- 位置：installer/packkit/defaults.py:44-72
- 类别：并发与RT
- 证据：`apply_defaults` 把目标路径写进源码树内固定文件 `app/auradsp_app/.auradsp_emit_defaults`，跑 flutter test 后在 finally 删除。两个打包进程并发（full/light 并行、两轮 release 并行）会互相覆盖标记、或一方 finally 删掉另一方正用的标记，默认层落错 staging 或不落；进程被强杀则标记残留，下次开发者手工跑该契约测试会意外产出。成功判据只有 `defaults/manifest.json` 存在：staging/bundle 副本里若已有上一轮的 defaults，生成器静默不产出时旧 manifest 照样通过，包内默认层与当前版本代码漂移无信号。flutter test 无超时，挂死即打包无限等待。
- 影响：并发打包是已知的提速手段（四件/两档），踩中时表现为默认层缺失或串档，且 strict=False 的 Linux 侧只警告不失败、更难发现。
- 建议：标记文件带唯一后缀并让生成器认领（或串行化 apply_defaults 加文件锁）；生成前删/改名既有 defaults/manifest 或校验 manifest 内版本/时间戳为本轮产出；subprocess 加超时。
- 需裁定：否

### INS-13 [中] AppImage 工具预检文案与实际行为相反：哈希不符不是「会重新下载」而是直接失败（原 A-13）
- 位置：installer/packkit/linux/appimage.py:80-112,199-225
- 类别：错误处理
- 证据：`preflight` 对缓存哈希不符给 note「缓存哈希不符，会重新下载」，release_plan 据此只报 WARN 放行；但 `fetch_pinned` 只在文件缺失时下载，哈希不符是删除坏缓存后 die——本轮打包必失败、重跑才自愈。另 `_download` 临时名固定 `dest + .part`，两进程并发下载同一工具会互相截断/rename 对方半成品（最终靠 SHA256 兜底 die，不会用坏工具，但会无故失败）；`read_pins` 重名条目后行静默覆盖、sha 只查长度不查 hex、url 不要求 https（靠哈希兜底）。
- 影响：预检 WARN 给出「能自愈」的错误预期，实际中途失败；并发首建 AppImage 随机失败。
- 建议：fetch_pinned 哈希不符时删除后重新下载一次再校验（与文案对齐），或把预检 note 改为阻塞说明；下载临时名带 pid/uuid。
- 需裁定：否

### INS-14 [中] Linux 交付自检只验封装可读，不验内容/版本/projectM 件，错包也能过（原 A-14）
- 位置：installer/packkit/linux/release_plan.py:190-216
- 类别：测试缺口
- 证据：`post_check` 对 deb 只跑 `dpkg-deb --info/--contents` 看 rc（输出丢弃），对 tar 只查顶层目录名出现，对 AppImage 只查可执行位+ELF magic。不核对：deb control 的 Version 与本轮版本、包内 `lib/auradsp_projectm_bridge.so` 与 `libprojectM-4.so.4` 在位、driver deb 的 modprobe 配置内容、portable 内主程序在位。不匹配任何后缀的文件静默跳过；`ver` 为空 dict 时（publish_delivery 默认参数路径）直接 KeyError 而非 die。
- 影响：A-04 的旧包冒充、A-03 的配置漂移、版本号写错等都能穿过自检进入 deliver 目录；自检给出的信心大于其实际覆盖。
- 建议：解析 --info 的 Version 字段与 ver 比对；--contents/tar 清单断言必需件集合；AppImage 至少校验 squashfs magic 或 --appimage-offset 可读；未知文件类型 die。
- 需裁定：否

### INS-15 [中] deb/portable/driver 产物就地直写最终路径，失败即毁掉上一份好包（原 A-15）
- 位置：installer/packkit/linux/deb.py:184-191；installer/packkit/linux/driver_deb.py:148-155；installer/packkit/linux/portable.py:62-75；对照 installer/packkit/linux/appimage.py:177-192
- 类别：正确性
- 证据：AppImage 已按铁律改临时文件+os.replace，但其余三件仍把 dpkg-deb/tar 的输出直接指向 `out_dir` 下最终名。dpkg-deb/tar 中途失败（磁盘满、Ctrl-C）会在最终路径留截断文件、覆盖上一份完好产物；直调 pack.py --out dist 时 dist 里同名旧包即被毁。release 编排下 out 是 work 目录、失败即整轮中止，危害较小；直调与手工投递路径危害实在。
- 影响：一次失败打包把可交付的上一份产物变成坏包，且同名同地、无从分辨新旧。
- 建议：三件统一先写同目录临时名、成功后 os.replace（与 AppImage 同口径）。
- 需裁定：否

### INS-16 [低] what-if 与空选模式的假绿：none 档 what-if 真删目录，--only "," 成功产出零件（原 A-16）
- 位置：installer/packkit/resources.py:173-186；installer/packkit/staging.py:28-40；installer/packkit/linux/modes.py:34-44；installer/packkit/linux/cli.py:73-101
- 类别：正确性
- 证据：`apply_resources(kind="none")` 不看 what_if 直接 rmtree 资源目录；现调用方都传副本故未酿祸，但函数契约（what-if 不落盘）已被破坏，后来者直传真 staging 即删数据。`prepare_staging_copy` 在 what-if 下仍整树复制 staging 并写 build-info（浪费且与「不落盘」口径相悖）。`parse_only(",")` 解析出空元组，modes.run 产出零件，cli 打印「未选中任何模式」后 rc=0——脚本化调用会把零产物当成功。
- 影响：假绿与契约侵蚀；当前实际危害低。
- 建议：none 分支补 what_if 早退；parse_only 空结果 die；prepare_staging_copy what-if 时跳过复制只做推演。
- 需裁定：否

### INS-17 [低] zip/tar「可复现」口径不成立：mtime/属主进包，zip 丢空目录与链接（原 A-17）
- 位置：installer/packkit/archives.py:1-32；installer/packkit/linux/portable.py:6-7,62-70；installer/packkit/linux/deb.py:92-101,123-130
- 类别：契约一致性
- 证据：archives 头注释称排序使 zip「逐字节可复现」，但 `zf.write` 把文件 mtime 与权限位写进条目，同内容不同 mtime 即不同哈希；空目录被 rglob 过滤丢弃，符号链接被解引用成普通文件（链接语义丢失）。portable tar 只 --sort=name，gzip 头时间戳、条目 uid/gid/uname/mtime 全随构建机（还泄漏构建用户名）。deb changelog 用当前时间、gzip -n 只救了压缩头。后果是「哈希相同=同内容」只在单向成立，反向（内容同而哈希异）恒真，削弱 A-04 所述上轮比对的判别力——比对只能抓「全同」，抓不了「该变没变」。
- 影响：可复现构建与哈希审计口径打折；非功能故障。
- 建议：zip 用固定 ZipInfo date_time+external_attr 写入；tar 加 --owner=0 --group=0 --numeric-owner --mtime 固定值并用 gzip -n 管道；或修正注释口径、明确不承诺可复现。
- 需裁定：是（是否立项可复现构建）

### INS-18 [低] deliver 归集不防重名/路径穿越，commit 存在 TOCTOU 窗口（原 A-18）
- 位置：installer/packkit/deliver.py:46-71,74-104
- 类别：安全
- 证据：`materialize` 对 `item.name` 不做校验：含 `../` 或绝对路径即写出 staging 之外；两件同名时后者 chmod+unlink 覆盖前者，`write_sums` 按名建 dict 静默合并，交付目录少一件而清单自洽。`commit_staging_dir` 先 lexists 再 os.replace，两步之间正式目录被创建时，POSIX 上 replace 到空目录会成功覆盖、到非空目录报错——并发同轮次两进程行为不一致。`make_dir`（exist_ok=True 直接开正式目录）与现行「拒绝覆盖」口径相悖，现仅测试在用，是留给后来者的陷阱。
- 影响：调用方目前都传内部常量名，实际风险低；属纵深防御缺口。
- 建议：materialize 校验 name 为纯文件名且不重名；删除或改造 make_dir 与拒绝覆盖口径一致。
- 需裁定：否

### INS-19 [中] 版本解析 CLI 对缺参/未知参不设防，格式校验放行前导零（原 A-19）
- 位置：installer/shared/version_resolver.py:34,61-81；installer/packkit/version.py:16,28-37；installer/release.py:285,300-305
- 类别：错误处理
- 证据：`--get`/`--check-tag` 缺值时 `argv[index+1]` IndexError 抛 traceback；未知参数被忽略、照常打印 export 行（被 eval 的脚本拼错参数会静默拿到默认值）。VERSION_RE 放行 `01.02.03` 前导零与 build 前导零，tag 与规范形不一致时靠 --check-tag 才暴露。release.py 里 resolve_version 先在 285 行无条件调用、300 行 try 里再调一次拼门禁——真失败时在门禁表打印前就 die，try 的 FAIL 分支实际不可达（死代码式防御）。
- 影响：排障体验与口径卫生；版本真相源本身未被绕过。
- 建议：argparse 化或显式校验参数；正则拒绝前导零（或规范化后比对）；删 release.py 重复调用、把首次解析纳入 try。
- 需裁定：否
- 合并证据（原 E-09「版本格式校验放行修订号两位数，与「修订号一位起、超 9 进位」规则冲突；--version 可覆盖真相源」）：
  - 位置：installer/docs/01_distribution_architecture.md:7,68；05:130 + installer/shared/version_resolver.py:29（VERSION_RE 修订段 \d{1,2}）、packkit/version.py:17,29-35（--version 覆盖 pubspec，仅格式校验）
  - 类别：契约一致性
  - 证据：0.1.10 可通过全部打包校验，与进位规则相悖；且任一 pack 入口 --version 可产出与 pubspec/tag 不一致的产物名，文档「统一真相源/标签不一致即中止」未提此后门。建议：收紧正则为修订段一位（或裁定放宽规则改文档），并登记 --version 仅限演练。需裁定：是

### INS-20 [低] build-info 清单刷新失败只警告、追加段重复且换行不钉 LF（原 A-20）
- 位置：installer/packkit/manifest.py:13-36；installer/packkit/linux/cli.py:84-90
- 类别：错误处理
- 证据：`refresh_dist_manifest` 在工具缺失时静默 return、rc 非零只 warn，包内 build-info 可能过期/缺失而打包照常成功，post_check 也不验。`refresh_build_info` 每次追加一段「# pack.py 附加记录」不去重，重复打包 staging 副本外（直调路径）会叠段；write_text 未钉 newline="\n"，Windows 上写 CRLF，与 hashing.py 的 LF 纪律不一致（build-info 参与哈希比对时会漂移）。
- 影响：清单可信度打折；与 A-14 叠加时过期清单无人察觉。
- 建议：发行路径刷新失败 die、便利路径 warn（与资源对账同口径）；追加段先剥旧段；钉 LF。
- 需裁定：否

### INS-21 [低] 包内容静默降级：deb 图标全缺不报错，权限规范化剥脚本执行位，描述/版权文案过期（原 A-21）
- 位置：installer/packkit/linux/deb.py:31-36,58-68,154-164；installer/packkit/linux/perms.py:52-94；installer/linux/snap/snapcraft.yaml:14-18；installer/linux/portable/README.portable.md:14-17
- 类别：契约一致性
- 证据：deb 图标逐尺寸缺失即 continue、SVG 缺失也静默，图标全无时照常出包（desktop 引用 Icon=auradsp 成空指），而 AppImage 缺 256 图标是 die——同仓两种口径。perms.normalize_tree 把所有非 ELF 文件压 644，bundle 内自带 shell 脚本（插件/资源脚本）执行位被剥，靠调用方逐个 make_executable 恢复、漏一个即坏一个。deb DESCRIPTION 与 snap 描述仍写「system / virtual sink / snd-aloop」三模式，Linux 系统模式已取消（现为虚拟声卡/内核驱动两档）；copyright 写「All rights reserved」与项目 GPL-3.0 口径相悖；portable README 提示 `sudo modprobe snd-aloop` 无 index=2，与 A-03 同源漂移。
- 影响：装包后图标缺失、脚本不可执行、文案误导，均不阻塞打包故长期潜伏。
- 建议：图标至少 256 缺失 die；规范化保留原有任一执行位的非 ELF 文件（或维护显式清单并断言）；文案随模式/许可口径刷新。
- 需裁定：否

### INS-22 [低] 预留清单（flatpak/snap）与代码/文档多处不一致，真启用时会直接踩坑（原 A-22）
- 位置：installer/linux/flatpak/org.auradsp.AuraDSP.yml:32-48；installer/linux/snap/snapcraft.yaml:7-12,35-51；installer/linux/snap/README.md:20-37；installer/shared/README.md:5-16
- 类别：契约一致性
- 证据：flatpak 清单把 desktop 装为 org.auradsp.AuraDSP.desktop、图标装为 org.auradsp.AuraDSP.png，但 desktop 文件内 Icon=auradsp 不改名引用、图标对不上；sources 依赖仓内不存在的 bundle/ 与 desktop/ 目录、靠手工预置且无 projectM 必需件校验。snap organize 只映射 auradsp_app/lib/data/resources，bundle 的 defaults/、build-info 等顶层件被丢弃；version 写死 '0.1.0'，注释称「由 version_resolver 在 CI 中校验/注入」但仓内无此接线（grep 无命中）；snap README 的 plugs/command 示例与 snapcraft.yaml 实际内容不符（README 写 usr/bin/auradsp_app+gnome 扩展+network/removable-media，yaml 为 bin/auradsp 且无此三项）。shared/README 描述 assets/license/metadata 子目录，实际目录只有 version_resolver.py 与 README 本身。
- 影响：均为预留/文档面，不影响现行四件；启用商店形态时需先逐项对齐，否则产出缺默认层、图标失效、版本写死的包。
- 需裁定：否

### INS-23 [低] 死代码与重复实现：resolve_tiers/default_packs_dir/pubspec_version 等无生产调用（原 A-23）
- 位置：installer/packkit/linux/modes.py:47-55；installer/packkit/linux/bundle.py:85-86；installer/packkit/version.py:44-52；installer/packkit/deliver.py:46-52；installer/packkit/linux/release_plan.py:129-136
- 类别：死代码与冗余
- 证据：全仓 grep：`modes.resolve_tiers` 仅测试调用，生产单档门禁实际走 release_plan.normalize_tiers 的另一份实现（两份文案/口径已开始分叉，见 A-07）；`bundle.default_packs_dir`、`version.pubspec_version`、`deliver.make_dir` 无生产调用。命名注释（naming.py:45）还指向 resolve_tiers 为门禁来源，与实际执行点不符。
- 影响：维护者改错地方（改了 resolve_tiers 以为改了门禁）；A-03/A-02 同型漂移的温床。
- 建议：删无调用函数或让生产路径改走唯一实现；注释指向真实执行点。
- 需裁定：否

### INS-24 [高] 发布编排默认（未显式选模式）仍产出关闭验签的 unsigned Setup，绕过新加的 unsigned/skip 拦截（原 B-01）

**【2026-12-13 复核已完成】** 已由 `73eee09b`（fix(installer): INS-24 default orchestration to production signing）修复，登记册此前未回标。
- 位置：installer/packkit/windows/release_plan.py:142-145；installer/packkit/windows/cli.py:71-72；installer/packkit/windows/installer_build.py:38-54；installer/packkit/windows/signing.py:169-177
- 类别：安全
- 证据：`run_pack` 只拒绝显式 `signature_mode=="unsigned"` 或 `setup_signature_check=="skip"`；两者为 `None`（release.py 默认）时不转发任何签名参数，pack 侧 `resolve_signature_mode` 默认 `unsigned`，`installer_configure_args` 随之默认 `check="skip"` 并打开 `AURADSP_SETUP_UNSIGNED_TEST_ONLY=ON`。改动前此路径是 CMake 因「验签 ON + 无 pin」失败关闭（bootstrapper/CMakeLists.txt:20-23），本轮改为静默降级。既有单测只覆盖显式 unsigned 与 env 残留，未覆盖编排默认值。
- 影响：正式发布若忘带 `--sign/--signature-mode`，得到的是提权续跑不验 Authenticode 的 Setup，且日志只有一行警告；与 INS-12「未签名测试口径不得进入发行产物」及拦截文案自相矛盾。
- 建议：编排层把「有效模式」作为单一真相：setup 模式下 `signature_mode is None and not sign` 同样拒绝（或要求显式 test/production）；pack 直调保留 unsigned 默认。补编排默认值回归测试。
- 需裁定：是（unsigned 是否允许经编排默认出包）

### INS-25 [高] test/production 签名被套到 driver/portable 的 zip 产物上，完整发行必然在 signtool 处失败（原 B-02）
- 位置：installer/packkit/windows/cli.py:194-206；installer/packkit/windows/signing.py:272-299
- 类别：正确性
- 证据：主循环对每个 `dest.is_file()` 无条件 `sign_file`，driver/portable 产物是 `.zip`；signtool Authenticode 无 zip 的 SIP 提供者，无法签名。release.py 帮助文本自述该模式是「Setup 签名模式」，但实现按产物文件而非模式分发。旧 `--sign` 无证书时跳过掩盖了此点；新 test 模式自动建证、production 缺证即失败，于是 `--mode all --signature-mode test` 先打 driver zip 再签名失败，留下半成品且 setup 未产出。
- 影响：新签名模式在完整四件流程不可用；失败发生在打包中途，out 目录留未签名 zip，易被误当成品。
- 建议：仅对 setup exe（及明确可签的 PE）签名，zip 跳过并明示；或改用对 zip 的分离签名/清单哈希。签名失败时删除/隔离本次 dest。补 all 模式 + test 模式的 fixture（mock signtool 断言调用对象）。
- 需裁定：否

### INS-26 [高] 复用 installer 构建目录无策略/新鲜度印章：旧向导、旧 pin、旧验签开关可与本轮签名模式错配且全程绿灯（原 B-03）
- 位置：installer/packkit/windows/installer_build.py:58-107；installer/packkit/windows/modes.py:130-161；installer/packkit/windows/release_plan.py:204-211
- 类别：安全
- 证据：`resolve_installer_dir` 不带 `--build-installer` 时只查 `bootstrapper.exe` 与 `wizard/` 存在，不记录也不核对构建时的 signature_mode/setup_signature_check/publisher pin、向导版本或哈希；`mode_setup` 直接拼装，`post_check` 只验尾块/载荷，不验 Authenticode 签名者与 pin 一致。典型错配：旧目录为 unsigned+skip，本轮 `--signature-mode test` 签名出包但引导壳仍跳过验签；或旧 pin 为证书 A、本轮签证书 B，装机提权才失败。`build_installer_artifacts` 本身也不断言 shell/wizard 哈希较构建前变化（铁律「改向导比对哈希」无代码落点），runner 目录的陈旧残留文件被整树拷入。
- 影响：直调 pack.py（本地测试包的正规入口）可静默发出旧向导或验签策略与宣称不符的 Setup；四件哈希与上轮比对亦无代码兜底。
- 建议：构建时在 dist 写策略印章（mode/check/pin/版本/shell 与 wizard 关键文件哈希），复用时与本轮参数比对，不符即拒绝并提示 `--build-installer`；post_check 增验 Setup 签名状态与签名者。release 路径已强制重建，不受影响。
- 需裁定：否

### INS-27 [中] test 模式导出的测试证书被遗弃在 build 目录，未进入 Setup 载荷或交付件（原 B-04）
- 位置：installer/packkit/windows/installer_build.py:93-95；installer/packkit/windows/modes.py:140-161；installer/packkit/windows/release_plan.py:184-202
- 类别：契约一致性
- 证据：`export_test_certificate` 把公钥写到 `build/installer/dist/AuraDSP_TestSign.cer`，但 `mode_setup` 只取 `bootstrapper.exe` 与 `wizard/`，`collect` 也不收该文件，全仓无其它消费者。引导壳验签走 `WinVerifyTrust` + pin（bootstrapper.cpp VerifyTrustedPublisher），自签名证书未装入目标机 Root 时链验证失败，pin 救不回来。且该文件名与驱动测试证书同名、实为另一张证书，后续若有人手工取用极易混淆。
- 影响：test 签名 Setup 在干净目标机提权续跑大概率验签失败，导出动作给人「已随包」的错觉。
- 建议：明确 test 包的信任建立方式：证书随交付件单独出（改名区分于驱动证书）并附导入说明，或由向导在提权前引导导入；若定位仅限构建机自测，删除导出并在帮助文本写明。
- 需裁定：是（test 包的目标机信任模型）

### INS-28 [高] .cat 签名门把 HashMismatch 等非 Valid 状态一律按「测试签名未受信」放行，只要随包 .cer 指纹对得上（原 B-05）
- 位置：installer/packkit/windows/signing.py:110-140
- 类别：安全
- 证据：有签名者但 `status != "Valid"` 时，不区分 `UnknownError/NotTrusted`（测试根未装）与 `HashMismatch`（目录内容在签名后被改）、`NotSigned` 残留等状态；只要 `AuraDSP_TestSign.cer` 指纹与签名者一致就 `continue` 放行，且不设置 `signer_thumb`。铁律要求「在位验 .cat 有签名者」，但签名者存在 ≠ 目录未被篡改。
- 影响：.cat 被改动（或与 .sys/.inf 哈希脱钩呈现 HashMismatch）仍可出包，目标机 Code 52 或装入与签名时不同的驱动包内容。
- 建议：仅对明确的链未受信类状态走 .cer 背书路径，`HashMismatch` 等完整性状态无条件拒绝；背书放行时也登记 signer_thumb 并在日志明示状态。补状态矩阵单测（mock authenticode_info）。
- 需裁定：否

### INS-29 [高] install_vaio.ps1 的 install 不先删旧 DriverStore 包，补签修复包会被 pnputil 按包身份跳过、续用旧未签名 .cat（原 B-06）
- 位置：installer/windows/custom_installer/driver/install_vaio.ps1:150-178
- 类别：正确性
- 证据：install 只 `Remove-DevconDevices` 删设备节点，随后 `pnputil /add-driver /install`；从不枚举/删除已暂存的同名驱动包。DriverStore 包身份由 INF + 文件 Authenticode 哈希决定、不含目录签名，同版本「先未签名、后补签」的包会被判已存在（脚本甚至把 exit 259 + 设备存在判为「已是当前驱动」继续，:170-173），旧裸 .cat 继续生效。uninstall 路径已有完整的 oem 包枚举删除逻辑（:224-249），install 未复用。
- 影响：正是 r52 铁律场景的装机侧复发：用户拿修复包重装仍 Code 52，且脚本报成功。
- 建议：install 在 add-driver 前先删同名已暂存包（复用 uninstall 的枚举删除），或至少在 259 时核对暂存包 .cat 签名者与随包一致，不一致则删包重装。README 增补「补签修复须先 uninstall」的说明作为过渡。
- 需裁定：否
- 合并证据（原 E-03「DriverStore「先删旧包再装」铁律未落文档操作口径，且 install 路径不删旧包」）：
  - 位置：installer/docs/02_windows_installer_design.md:110-113（DRV 规约称装前必须彻底清理）；installer/docs/06_*.md:27；installer/windows/README.md:62 + installer/windows/custom_installer/driver/install_vaio.ps1:159-175（install 直接 pnputil /add-driver /install，259 判为已最新），delete-driver 仅在 uninstall 路径 :241
  - 类别：契约一致性
  - 证据：同版本「先未签名、后补签」包身份不含目录签名，pnputil 判已存在跳过暂存、Store 续用旧裸 .cat（r52 同类事故的装机侧）。文档只讲残留清理原则，未写明补签重装必须先 uninstall/delete-driver；向导与脚本 install 也不自动删。影响：照文档重装多少次仍 Code 52。建议：06/windows README 补明示步骤，或 install 前无条件删同名旧包。需裁定：是

### INS-30 [高] projectM 缺桥只在「编排 + --build」时复验，直调 pack 与复用 staging 的发布可静默缺桥出包（原 B-07）
- 位置：installer/packkit/windows/release_plan.py:50-91,111-135；installer/packkit/windows/modes.py:59-161；installer/packkit/windows/cli.py:183-206
- 类别：契约一致性
- 证据：`_verify_projectm_bridge` 仅由 `prepare(build=True)` 在全栈构建后调用；`preflight` 无 projectM 门，`mode_portable/mode_setup/mode_staging` 与 cli 均不查 staging 内 `auradsp_projectm_bridge.dll` + `projectM-4.dll`。PM-NORM-1 铁律为「发行必需、缺桥拒包」，现实现把保证系于「刚跑过 build_windows」这一过程，而非产物本身。
- 影响：staging 被清理/换机/手工拼凑后直调 pack 或不带 `--build` 的 release，portable/setup 缺 MilkDrop 桥仍全绿出包，与 Linux 侧 required 清单口径不一致。
- 建议：把桥对存在性（及与 staging 同批的哈希记录）下沉到 portable/setup 打包门或 preflight FAIL；staging 便利模式可警告。
- 需裁定：否

### INS-31 [中] 签名策略组合校验不完整：矛盾组合静默改义或迟至 CMake 才失败（原 B-08）
- 位置：installer/packkit/windows/signing.py:169-180,240-246；installer/packkit/windows/installer_build.py:33-54；installer/packkit/windows/release_plan.py:137-176
- 类别：契约一致性
- 证据：①`--sign --signature-mode unsigned` 时 unsigned 优先、静默不签（编排仅 setup 拦截，portable 不拦）；②`unsigned + --setup-signature-check verify` 生成「验签 ON + 无 pin」，迟至 CMake configure 才 FATAL，报错不提签名模式；③`production` 无任何证书时同理先死在 CMake 而非签名凭据检查；④`test` 模式静默忽略显式 `--cert-thumbprint`/PFX；⑤编排 API 传入非法 `setup_signature_check` 字符串（如大写 `SKIP`）时 `installer_configure_args` 只验类型不验值，非 `verify` 一律按 OFF 处理，绕过编排的 `== "skip"` 拦截（CLI choices 目前挡住此路）。
- 影响：策略意图与产物不一致或失败点远离原因，排查成本高；⑤为 API 层安全校验缺口。
- 建议：在 cli 入口做组合矩阵校验并一次性报错（sign 与 mode 互斥、unsigned+verify 拒绝、production/test 凭据预检、check 值域校验下沉到 installer_build）。
- 需裁定：否

### INS-32 [中] --what-if 在 staging 与 setup+build-installer 路径有真实副作用，dry-run 不 dry（原 B-09）
- 位置：installer/packkit/windows/modes.py:98-138；installer/packkit/windows/installer_build.py:100-107；installer/packkit/windows/cli.py:177-206
- 类别：正确性
- 证据：`mode_staging` 不看 `what_if`（仅 apply_defaults 传参），照常 `build_driver()`、`complete_payload_tree` 写 staging 本体、刷 manifest；`mode_setup` 在 what-if 判断前调用 `resolve_installer_dir`，带 `--build-installer` 时真跑 cmake/flutter、rmtree 并重建 installer dist，test 模式还会真建证书。编排层靠「what-if 不传 --build-installer」绕开，直调 pack 无此保护。反之 portable/setup 的 what-if 又不查签名凭据与 projectM，预检结论不可靠（见 B-07）。
- 影响：预检改动工作树与构建目录，可能毁掉待复用的 installer 构建；「what-if 通过」也不能预示真打成功。
- 建议：what-if 在 cli 层统一短路为只读探测（资产/凭据/策略校验），模式函数不得在 what-if 下写盘或构建。
- 需裁定：否

### INS-33 [中] 驱动新鲜度门只比源码与 .sys/.cat 的 mtime，不验目录哈希绑定与 INF 产物，脱钩的 .cat 可洗绿（原 B-10）
- 位置：installer/packkit/windows/driver.py:65-140；installer/packkit/windows/signing.py:82-166
- 类别：正确性
- 证据：新鲜度取 `.sys/.cat` 中较旧者与源文件 mtime 比较，不比较 .sys 与 .cat 的先后/哈希关系：.sys 在 Inf2Cat 之后被重编（mtime 更新、源码更旧）时门照样通过，签名门也只验 .cat 签名者，目录内哈希与现行 .sys/.inf 脱钩无人发现。`build_driver` 只断言 .sys 被重写，不断言 .cat 被重生成；sign_drivers 随后给旧 .cat 签名刷新 mtime，新鲜度与签名双绿。源文件清单还漏 `.c/.rc/.def/.inx/*.props/*.targets` 与 common 子目录，改这些输入不触发陈旧判定。git 检出/clock skew 下纯 mtime 口径本身亦脆弱（+1s 容差）。
- 影响：发出与源码/目录不一致的驱动，目标机 Code 52 或静默旧行为，正是新鲜度门要防的事故形态。
- 建议：打包门增验 catalog 哈希绑定（解析 .cat 或用 signtool verify /pa 对 INF 包验证）；build_driver 后断言 .cat mtime 不早于本次构建且晚于 .sys；补全源清单。
- 需裁定：否

### INS-34 [中] 驱动/APO/ASIO 产物发现按「递归找最新 mtime」选件，可混选陈旧备份、Debug 与不同批次的四件（原 B-11）
- 位置：installer/packkit/windows/driver.py:29-62；installer/packkit/windows/toolchain.py:25-112；installer/packkit/windows/driver_payload.py:91-124
- 类别：正确性
- 证据：`find_driver_dir` 候选只要求准确 .sys/.cat 名 + 任意 .inf，评分的「类型数」恒为 3，实际只比目录内任意文件（含 .cer/devcon）的最新 mtime，陈旧备份目录被 touch 即可劫持；`find_asio_driver` 全树递归取最新（不分 Release/Debug/legacy），规范名有任意旧件即压过更新的别名件；APO 四件各自独立选件，可拼出 Release/Debug、不同日期的混合组合，无同批印章。devcon 优先用驱动目录里的现成件且只查存在，不验架构/版本，陈旧 x86 devcon 可随包。
- 影响：包内二进制与本轮构建不一致且无日志点名来源批次，复现「二进制与源码不符」类事故。
- 建议：优先标准输出目录并要求同目录同批（记录各件路径+哈希进 build-info 并在日志打印）；递归兜底时排除备份/legacy 并警告；devcon 验 PE 架构。
- 需裁定：否

### INS-35 [中] 载荷组装不清理 dest 陈旧文件，旧 driver 件与根目录 ASIO 副本可继续随包（原 B-12）
- 位置：installer/packkit/windows/driver_payload.py:104-189；installer/packkit/windows/payload.py:23-42
- 类别：正确性
- 证据：`stage_driver_files` 只覆盖写入、不清 dest：staging 本体或其副本里上一轮的额外 .sys/.inf/.cer/devcon、已改名文件会原样进 portable/setup（签名门会验多余 .cat，但多余 .sys/.inf/.cer 无人管，旧 .cer 还会被当作本轮背书）；`complete_payload_tree` 也不删除 work 根目录的旧 `auraasio_driver.dll`，与「ASIO 只进 driver/、根副本废止」口径冲突。`_copy_driver_binaries` 按后缀全拷，驱动目录里的无关 .inf/.cer 一并入包。签名门在组装中段执行，后续 APO/模板拷贝若同名（显式资产路径改名时）可覆盖已验的 .cat/.cer。
- 影响：包内容取决于 staging 历史而非本轮输入，布局契约与签名门结论都可能被陈旧件污染。
- 建议：组装前按白名单清理 dest/driver 与根 ASIO 副本；驱动件按准确文件名拷贝；签名门移到组装最后一步对最终 dest 执行。
- 需裁定：否

### INS-36 [中] Setup 自检不验向导清单哈希与偏移闭合，ZIP-W 内向导被替换仍判 OK（原 B-13）
- 位置：installer/packkit/windows/setup_image.py:60-187
- 类别：安全
- 证据：`build_wizard_zip` 在 manifest 里登记了向导每文件 sha256，但 `verify` 只核 `payloadSha256` 与 `payloadFiles`，从不核 `manifest["files"]` 与 ZIP-W 实际条目；offsets 检查只要求 `off_w < off_p` 且载荷尾与尾块相接，不要求 `off_w+len_w == off_p`，flags 不验。载荷有尾块哈希保护，向导本体在 unsigned/skip 策略下无任何完整性锚（引导壳亦不读 manifest）。
- 影响：`--verify` 与 release post_check 对「向导被换」给出假绿；提权运行的正是向导代码。
- 建议：verify 增核 manifest files 全量哈希与条目集合、偏移严格闭合；或在文档中明确 verify 不覆盖向导完整性、仅靠 Authenticode。
- 需裁定：否

### INS-37 [中] 签名后 Setup 的尾块定位只读 4KB 头且不验 PE 数据目录数，存疑的边界可误判（原 B-14）
- 位置：installer/packkit/windows/setup_image.py:104-128
- 类别：正确性
- 证据：`_footer_offset` 只读文件头 4096 字节解析 PE 头，`e_lfanew` 或可选头超出 4KB 的壳（大 DOS stub/附加段）直接回落到「文件尾-80」，签名后证书表在尾块之后必然误判 magic 失败；同时不校验 `NumberOfRvaAndSizes > 4` 就读安全目录，目录数不足时读到的是后续节表数据。证书表与尾块间距只容忍 0-7 字节对齐填充，未见对 signtool 实际填充的测试夹具（既有单测只覆盖未签名尾块）。
- 影响：当前 bootstrapper 头部尺寸下大概率无事，但壳一旦变化，签名包自检假红、post_check 误杀发行。
- 建议：按 `e_lfanew` 定向读头、校验目录数；补一个真实签名 PE 夹具（或合成证书表）覆盖 `_footer_offset`。
- 需裁定：否

### INS-38 [中] install_vaio.ps1 uninstall 失败仍 exit 0，且驱动文件缺失时连卸载都被拒绝（原 B-15）
**【2026-12-28 已修：随包驱动文件检查只管 install（卸载靠已发布包名 + 硬件 ID，文件坏了也能卸）；卸载时 DriverStore 包删不掉改为 exit 9（此前 exit 0 加一行 warnings），脚本头与 README 退出码表补齐 8／9；App 卸载侧按码给文案（2 需管理员／9 包残留，l10n 三语）。向导回滚路径对非零退出码本就记 warning，未改。契约测试增三项，换回旧脚本三项全红】**
- 位置：installer/windows/custom_installer/driver/install_vaio.ps1:144-148,213-290
- 类别：契约一致性
- 证据：包删除失败只置 `$pkgDeleteFailed` 写日志，结尾无条件 `exit 0`（:284-289）；devcon 缺失/删除失败、未找到已发布包同样 0。调用方（向导/App）按退出码判成败，会把残留 DriverStore 包/设备节点报成卸载成功。另一面，uninstall 在分发前先 `Test-DriverFiles`，安装目录里 .sys/.cat 被删或损坏时 exit 4，连枚举删包这条不依赖随包文件的路径也走不了。
- 影响：卸载假成功与「坏了就卸不掉」两个方向都误导用户与上层状态机。
- 建议：删除失败给独立退出码（如 9）并同步 README/调用方；uninstall 只要求能枚举已发布包，不以随包文件齐全为前提。
- 需裁定：否

### INS-39 [中] install_vaio.ps1 的成败判读依赖英文 devcon 输出与未过滤的 PnP 枚举，中文系统/幽灵设备下误判（原 B-16）
- 位置：installer/windows/custom_installer/driver/install_vaio.ps1:59-62,84-120,185-208,276-282
- 类别：平台条件
- 证据：devcon 重启待定靠匹配英文 `reboot`、重启必需成功靠 `Drivers installed successfully` 全串，中文 Windows 的 devcon 输出本地化后两处均失配（后者使 exit 8 场景误报 exit 6 失败）；pnputil 枚举已做双语处理，devcon 未做。`Get-VaioDevices` 用 `Get-PnpDevice` 不加 `-PresentOnly`，已拔除的幽灵设备也计数，污染 status、pnputil 259 判读与卸载残留判读。`Get-TestSigning` 不查 bcdedit 退出码，非管理员 status 时把查询失败报成 testsigning=False（存疑：`Yes` 值在中文 BCD 输出是否本地化未实测）。
- 影响：中文目标机上安装结果误报、状态体检失真，正是随包脚本的主要用户面。
- 建议：devcon 判读改以退出码 + 设备状态（PresentOnly、ProblemCode）为准，字符串匹配只作辅助并补中文串；bcdedit 失败时报 unknown。
- 需裁定：否

### INS-40 [中] PFX 口令经 signtool 命令行 /p 传递，进程列表可见，与 INS-13 的环境传递口径不一致（原 B-17）
- 位置：installer/packkit/windows/signing.py:25-44,272-299
- 类别：安全
- 证据：PFX 指纹解析已特意把口令经子进程环境传给 PowerShell 并注释「绝不拼进命令串（进程列表可见）」，但 `sign_file` 把同一口令放进 signtool argv 的 `/p` 参数，同机任意进程可经命令行枚举读到。production 模式才走此路，恰是真证书场景。
- 影响：发布机上 PFX 口令暴露面与既有加固结论相悖。
- 建议：改用证书存储区指纹签名（/sha1）或 signtool 的环境/文件口令方式；至少在文档中登记该暴露并要求发布机隔离。
- 需裁定：否

### INS-41 [中] 测试证书按主题名复用且每签一文件重查证书库，选错证/竞态可致 pin 与签名者不一致（原 B-18）
- 位置：installer/packkit/windows/signing.py:183-222,240-299；installer/packkit/windows/installer_build.py:29-55
- 类别：正确性
- 证据：`_test_cert_thumbprint` 只按 `Subject='CN=AuraDSP Test Signing'` + 有私钥 + 未过期选最新到期者，不验代码签名 EKU/生效期/自签名，同名异证（手工导入、旧轮次）可被选中；`resolve_signer_thumbprint` 无缓存，configure、导出、每个产物签名各 spawn 一次 PowerShell 重查，并行打包时另一进程新建证书可使后续签名者与已钉入引导壳的 pin 分叉。`_run_ps` 60s 超时抛 `TimeoutExpired` 未被各调用方捕获，签名门只接 `RuntimeError`，超时以堆栈形式失败（仍失败关闭）。
- 影响：test 包提权验签偶发失败且难复现；证书选择不可预测。
- 建议：进程内缓存指纹、按 EKU+自签名过滤并在日志打印所选指纹；超时统一转 die/RuntimeError。
- 需裁定：否

### INS-42 [低] CLI 契约卫生：未知/空模式迟校验、--clean 与若干导入为死代码、staging/verify + --sha256sums 必崩（原 B-20）
- 位置：installer/packkit/windows/cli.py:37,78,87-90,192-210；installer/packkit/windows/installer_build.py:16-17；installer/packkit/windows/driver.py:24-25
- 类别：死代码与冗余
- 证据：`--mode ""` 得空模式列表直接「完成」exit 0 无产物；未知模式在驱动门/构建之后、且排在它前面的模式已产出签名后才报错，留半成品。`--clean` 解析后无人消费；cli 的 `resolve_signature_mode`、installer_build 的 `sign_file`、driver 的 `DRIVER_INF_NAME/DRIVER_CER_NAME` 均未使用。`--mode staging|verify --sha256sums` 时 produced 含目录路径，`merge_sha256sums` 对目录取哈希抛 `IsADirectoryError` 堆栈。`--zip-level` 不验范围，非法值迟至压缩时抛错。
- 影响：脚本化调用的失败信号不可靠，死参数误导使用者以为已清理。
- 建议：入口处校验模式集合非空/合法/去重与 zip-level 范围；删除或实现 --clean；sha256sums 只收文件产物。
- 需裁定：否

### INS-43 [低] Setup 拼装/自检全量载入内存且非原子写，失败留同名坏包（原 B-21）
- 位置：installer/packkit/windows/modes.py:140-161；installer/packkit/windows/setup_image.py:82-101,131-187
- 类别：性能
- 证据：payload/wizard/shell 全以 bytes 驻留，manifest 生成再逐文件读入，verify 又整段读 payload 与 wizard 并 `testzip` 全解压，full 资源档下内存数倍于包体。`assemble` 直接 `open(dest,'wb')` 截断同名旧包后顺序写，中途失败（磁盘满/中断）在 out 留同名截断 exe；verify 对不存在路径抛堆栈而非返回 False，偏移异常时仍按尾块长度尝试大读。
- 影响：大包打包内存峰值高；坏包与好包同名同地，靠人肉哈希区分。
- 建议：流式拼装与校验、写临时文件后原子改名；verify 入口先验文件存在与偏移合理性再读。
- 需裁定：否

### INS-44 [低] 文档与实现口径漂移：README 退出码缺 8、目录清单与实际载荷不符、pack.py 仍称根目录 ASIO（原 B-22）
- 位置：installer/windows/custom_installer/driver/README.txt:12-18,33-35；installer/windows/pack.py:25-28；installer/packkit/windows/modes.py:73-75；installer/packkit/windows/signing.py:9-10
- 类别：契约一致性
- 证据：README 退出码表只到 7，脚本与 App 已用 8（重启必需）；目录清单列 `AuraDSP_TestSign.cer` 为常备件，但签名门允许缺 .cer 仅警告出包，清单又漏 APO 四件与引擎 DLL；pack.py 与 modes 注释仍称 staging「根 ASIO」，与 2026-12-02「驱动只进 driver/」裁定及 payload.py 实现矛盾；signing.py 模块头仍称 sign_file「证书未配置时跳过」，与新模式失败关闭相反。
- 影响：手动安装用户按 README 判读退出码与目录内容会误判；维护者按注释改代码易回退布局。
- 建议：同步三处文档；README 清单标注 .cer 可能缺失及 APO 件。
- 需裁定：否

### INS-45 [高] 提权卸载的 install_manifest.json 无完整性钉定且 installDir 不校验，可指向任意目录删文件/执行（原 C-01）
- 位置：installer/windows/custom_installer/bootstrapper/bootstrapper.cpp:1128-1139；wizard/lib/src/app.dart:370-388；wizard/lib/src/engine/install_engine.dart:1244-1562（uninstall 全程）
- 类别：安全
- 证据：resume_options 有 SHA256 钉定，install_manifest 只是从 uninstall.exe 旁 CopyFileW 进受保护 session，无摘要、无字段校验；向导读入后直接以 manifest.installDir 为卸载根：keepData=false 时枚举该目录全部文件并按 classifyUninstallPath 删除清单外文件（update_policy.dart:165-177），且先以管理员身份运行该目录下 driver\apo_config.exe、install_vaio.ps1、regsvr32 加载 ASIO DLL。manifest 位于用户可写安装目录（每用户安装）或可被同用户进程在提权前改写；把 installDir 改指用户文档目录即可借用户一次 UAC 同意批量删文件，改指预置 driver\ 脚本目录即提权执行。uninstall 页仅展示 installDir 一行小字，不构成有效确认。
- 影响：跨 UAC 边界的数据删除/代码执行，与 resume 双摘要钉定的设计意图不一致，是当前提权链最薄一环。
- 建议：与 resume_options 同模式钉定 manifest 摘要（提权前向导计算、经命令行传入、bootstrapper 对受保护副本复算）；并校验 manifest.installDir 归一后等于原 uninstall.exe 所在目录、末段为 AuraDSP，不符失败关闭。
- 需裁定：是（钉定协议扩展）

### INS-46 [高] 提权向导执行旧安装目录内未验真的 exe/ps1/DLL（APO 分离、卸载驱动、ASIO 反注册）（原 C-02）
- 位置：wizard/lib/src/engine/install_engine.dart:1043-1063（_cleanupApo）、1299-1345（卸载 ASIO/VAIO）；覆盖升级在解压前即调用 _cleanupApo（:520-535）
- 类别：安全
- 证据：apo_config.exe、install_vaio.ps1、auraasio_driver.dll 均取自 installDir 现有文件，执行/加载前不与 manifest.files 的 sha256 比对。每用户安装目录同用户可写：中完整性进程预置/替换这些文件后，用户运行覆盖升级或卸载并同意 UAC，即以管理员执行攻击者代码。安装步的 VAIO/ASIO 在解压后运行、文件已被可信载荷覆盖，相对安全；问题集中在解压前的 APO 分离与整个卸载流。
- 影响：经典安装器提权劫持面；与 C-01 叠加时无需改 manifest。
- 建议：执行前按 manifest 摘要验真（缺失/不符则跳过并警告）；或把 apo_config/驱动脚本从可信载荷解到受保护 session 再运行。ASIO 反注册同理。
- 需裁定：是（验真失败时降级口径）

### INS-47 [高] 覆盖升级备份步未做路径守卫，旧清单相对路径可穿越读写（原 C-03）
- 位置：wizard/lib/src/engine/install_engine.dart:542-575
- 类别：安全
- 证据：备份循环直接 `File(p.join(o.installDir, f.path))` 读、`File(p.join(backupDir, f.path))` 写，f.path 来自磁盘上的旧 install_manifest.json，未过同文件已有的 _withinDir 守卫（删除/回滚路径都过了，:833、:978）。f.path=`..\..\evil` 时提权向导可读安装目录外文件并写到受保护 session 外（backupDir 在 session 内，`..` 可逃逸），内容为被读文件原文。
- 影响：提权任意文件读+写（写内容受源文件约束）；旧清单可被同用户进程预先篡改。
- 建议：备份前对 src/dst 双侧 _withinDir 校验，越界跳过并警告，与 stale 删除口径一致；顺带校验 f.path 非绝对路径。
- 需裁定：否

### INS-48 [高] 受保护 session 根在用户可写 %TEMP% 下先建后加固，存在 TOCTOU 窗口（原 C-04）
- 位置：installer/windows/custom_installer/bootstrapper/bootstrapper.cpp:636-690（CreateProtectedSession）、:545-550（CreateProtectedDirectory）
- 类别：安全
- 证据：本轮把受保护根从 ProgramData 固定名改为 GetTempPathW 下随机名，但创建方式是 CreateDirectoryW(nullptr) 后再 SetNamedSecurityInfoW 改 owner/DACL、再校验。两步之间目录继承 %TEMP% 的 ACL（同用户可写）：随机名不可预测，但同用户进程可枚举 %TEMP% 发现新目录，在窗口内抢占——删/改名空目录并换 junction 时，ApplyProtectedDacl 会把 owner/DACL 写到 junction 目标上（随后 Validate 因 reparse/路径不符失败关闭，但目标 ACL 已被改）；或预置子项使后续 session 创建/清理行为偏离。旧 ProgramData 方案父目录非用户可写，无此窗口。
- 影响：提权进程对任意目录改 owner/DACL（需赢得毫秒级竞态，存疑其实际可利用性，但窗口真实存在）；失败关闭只保完整性不保副作用。
- 建议：创建时即带目标安全描述符（解决注释所述 SeTakeOwnershipPrivilege 问题可先建仅 BA/SY DACL、owner 随后转移，但 DACL 须在创建瞬间生效）；或回到非用户可写父目录（ProgramData）+随机名；或创建后以句柄为锚用 SetSecurityInfo 并复核句柄最终路径未变再继续。
- 需裁定：是（父目录选址）

### INS-49 [中] 新增 AURADSP_SETUP_SIGNATURE_CHECK=OFF 使提权 resume 跳过发布者验签，且无构建期警告（原 C-05）
- 位置：installer/windows/custom_installer/bootstrapper/CMakeLists.txt:16-27、46-48；bootstrapper.cpp:262-266
- 类别：安全
- 证据：OFF 时 VerifyTrustedPublisher 直接返回 true，提权 resume 只剩载荷/resume 摘要钉定——而两摘要都由未提权调用方经命令行提供，对「被替换的 Setup 本体」无约束（ZIP-W 向导运行时亦无独立哈希，全靠 Authenticode 覆盖）。CMake 仅在 ON 且无指纹时 FATAL；OFF（无论有无指纹）静默通过。packkit 以 --signature-mode 非 verify 时传 OFF（分区外已核），即当前无正式签名发行路径下提权链实际无发布者锚。
- 影响：若该模式进入正式发行包，任何同用户进程可构造 Setup 副本+自洽摘要诱导用户 UAC 后以管理员运行任意向导代码；属已知发行风险（驱动正式签名未落地）的同源项，但不应无声。
- 建议：OFF 时构建期 WARNING 并在产物元数据/向导 UI 明示未验签；发行门禁对 OFF 产物单独登记放行，不与 verify 产物混同。
- 需裁定：是（发行口径）

### INS-50 [中] 系统工具裸名调用 + 工作目录指向用户可写目录，存在 exe 种植劫持（原 C-06）
- 位置：wizard/lib/src/engine/install_engine.dart:655、897、1330（powershell.exe，workingDirectory=driver 目录）、1126-1140（sc.exe）、1243-1255（_createShortcut powershell.exe）；wizard/lib/src/engine/win32.dart:565、573（taskkill）、599（reg）；app.dart:346（notepad）、797（control）
- 类别：安全
- 证据：Dart Process.run 以裸名启动时走 CreateProcess 搜索序（调用方目录→当前目录→System32→PATH）。VAIO 安装/回滚/卸载三处把 workingDirectory 设为 installDir\driver（每用户安装时用户可写、且解压不清理未知文件），预置 powershell.exe 即可在提权向导中被优先执行；其余裸名调用 cwd 为向导目录（提权时受保护、未提权时同用户会话目录，风险较低）。同文件 registerAsioDll/spawnHiddenCleanup 已用 SystemRoot 绝对路径，口径不一致。
- 影响：与 C-02 同类提权劫持，种植点更隐蔽（不替换任何随包文件，验真随包文件也查不出）。
- 建议：全部系统工具改 %SystemRoot%\System32 绝对路径（powershell 用完整 v1.0 路径）；workingDirectory 改受保护 session 或 System32。
- 需裁定：否

### INS-51 [中] 静默/自动模式无退出码契约：bootstrapper 恒返回 0，向导失败也关窗或挂错误页（原 C-07）
- 位置：bootstrapper.cpp:1195-1216；wizard/lib/src/app.dart:670-700、730-760、212-224
- 类别：契约一致性
- 证据：非 resume 路径启动向导后立即 return 0；resume 路径 WaitForSingleObject 后不读 GetExitCodeProcess 恒 return 0。向导侧 silent 成功/失败都 _closeWindow（进程码 0），引擎前置抛错（摘要绑定、受保护 session 校验）走 _showError 后 silent 不关窗、挂在错误页无人值守。QuietUninstallString 与脚本化部署无法区分成功/降级/失败/挂死。
- 影响：静默安装/卸载的自动化契约不成立；降级（degradedReasons）只进 UI 不进退出码。
- 建议：定义退出码表（0 成功、非 0 失败、独立码降级）；bootstrapper resume 透传向导码，非 resume 的 silent 模式等待向导结束；silent 抛错路径也关窗并带码退出（exit(code)）。
- 需裁定：是（退出码表）

### INS-52 [中] 完成页以管理员令牌直接启动主应用/notepad/control（原 C-08）
- 位置：wizard/lib/src/app.dart:777-805（_finishAndClose）、339-347（_openDriverReadme）
- 类别：安全
- 证据：提权向导 Process.start(detached) 启动 auradsp_app.exe，子进程继承管理员令牌；主应用随后写配置/插件扫描均以管理员身份运行，产生管理员拥有的用户数据文件，后续未提权运行可能写不动；也是不必要的权限放大。notepad/control 同理。
- 影响：数据文件属主污染 + 权限放大，安装器常见反模式。
- 建议：经 explorer.exe 中介或 ShellExecute 以中完整性启动；或提权时禁用「启动应用」并提示手动启动。
- 需裁定：否

### INS-53 [中] 原生进程枚举固定 4096 PID 缓冲，超限静默截断（原 C-09）
- 位置：wizard/lib/src/engine/win32.dart:503-510
- 类别：正确性
- 证据：EnumProcesses 缓冲固定 4096 个 DWORD，needed 超出时 count 被 min 截断且无重试扩容。进程数 >4096 的繁忙机器上守卫进程可能落在截断区，guardedPids 返回空→覆盖安装撞文件占用或卸载删不掉，且无任何提示（与旧 WMI 全量枚举行为不一致）。新增测试只验注入枚举与本机小规模枚举，未覆盖超限。
- 影响：特定机器上进程守卫失效，表现为偶发安装失败，难复现。
- 建议：按 needed 扩容循环（needed>=缓冲时翻倍重试，上限设防）；或 CreateToolhelp32Snapshot 流式枚举。
- 需裁定：否

### INS-54 [中] Dart 侧 SDDL 语义校验弱于 C++ 侧：放行继承 ACE 与无继承标志 ACE（原 C-10）
- 位置：wizard/lib/src/engine/win32.dart:97-145；对照 bootstrapper.cpp:395-435
- 类别：契约一致性
- 证据：_isAllowedInheritanceFlags 接受 ID（INHERITED_ACE）且接受空标志（无 OI/CI）；注释却称「不含任何额外/继承 ACE」。C++ 侧拒绝 INHERITED_ACE。无 OI/CI 的 ACE 不向子项继承：若 session 目录 ACE 如此，向导在其中新建的 resume/payload 文件将落到默认 DACL 而非管理员-only，受保护语义被掏空而校验仍通过。另 owner 解析假设 O: 在 D: 之前且无 G: 段（indexOf('O:') 为 -1 时 substring 语义漂移），与 ConvertSecurityDescriptorToStringSecurityDescriptorW 的实际输出格式强耦合，无测试覆盖异常形态。实际由 bootstrapper 创建的目录恒为 OICI，故为纵深防御/双实现漂移问题而非现行可利用洞。
- 影响：两道门（bootstrapper 创建校验、向导复核）口径不一致，后续改动易在弱侧漏过。
- 建议：Dart 侧要求标志恰为 OI+CI 组合（容忍 ID 仅当与 OICI 同现需明确裁定）、拒绝空标志；owner 解析做存在性检查；补异常 SDDL 形态单测并与 C++ 用例对齐。
- 需裁定：否

### INS-55 [中] 载荷预检逐文件 readBytes 全量入内存且整包解码两遍（原 C-11）
- 位置：wizard/lib/src/engine/payload.dart:238-290（_preflightPayload）、308-320（extractPayload 再次 decodeStream）
- 类别：性能
- 证据：预检对每个条目 entry.readBytes() 整份载入算 SHA（单文件可达数十至数百 MB），与同文件后段「流式摘要避免内存峰值」的治理口径矛盾；且预检与正式解压各 decodeStream 一遍，deflate 载荷 CPU 翻倍。条目大小先与可信清单比对再读字节的顺序也未利用：bytes.length 检查在 readBytes 之后。
- 影响：大文件条目造成内存峰值，低配/虚拟机上安装期内存压力；总时长增加。
- 建议：预检改流式读条目算摘要（archive 包的 InputStream 分块），或预检与解压合并为一遍（先验后写需暂存时写 session 临时区再搬移）。
- 需裁定：否

### INS-56 [中] Process.run().timeout 不杀子进程，驱动/APO/音频服务操作超时后成孤儿继续跑（原 C-12）
- 位置：wizard/lib/src/engine/install_engine.dart:1055-1063（apo_config）、1126-1140（sc.exe）、1330-1342（VAIO 卸载脚本）
- 类别：错误处理
- 证据：Future.timeout 只放弃等待，不终止进程。VAIO 卸载脚本超时 3 分钟后向导继续删文件/注册表，脚本仍在操作 DriverStore/设备节点，两者并发竞态；apo_config 超时后同样与后续文件步并发。安装侧已用 runProcessWithTimeout（超时杀进程树），卸载/APO 侧未对齐。
- 影响：超时场景下状态不一致（驱动半卸、文件已删），且孤儿 powershell 持有文件句柄致清理失败。
- 建议：三处统一改 runProcessWithTimeout；sc.exe 查询循环同理。
- 需裁定：否

### INS-57 [中] 注册表快照写回把 DWORD 按十进制解析，reg query 输出为十六进制，类型被改成 REG_SZ（原 C-13）
- 位置：wizard/lib/src/engine/install_engine.dart:413-425（restoreTypedValues）；wizard/lib/src/engine/win32.dart:580-605（parseRegQuery/registryReadValues）
- 类别：正确性
- 证据：reg query 的 REG_DWORD 值形如 0x00000001，int.tryParse（十进制）返回 null，回退为字符串，registryWriteValues 以 REG_SZ 写回。覆盖升级回滚后 EstimatedSize/NoModify/NoRepair 类型漂移；且快照中 REG_EXPAND_SZ 值同样被写成 REG_SZ（parseRegQuery 丢弃类型信息）。现有单测若以十进制字符串构造快照则测不出。
- 影响：回滚后卸载注册表项类型错误，系统设置页读数异常（影响有限但属静默数据损坏）。
- 建议：parseRegQuery 保留类型或 restoreTypedValues 对 0x 前缀用 radix:16 解析；补真实 reg 输出形态的单测。
- 需裁定：否

### INS-58 [中] 回滚副作用标记无条件置位，写失败也执行撤销、可能删掉用户原有注册值（原 C-14）
- 位置：wizard/lib/src/engine/install_engine.dart:740-748（autostartWritten）、805-822（registryWritten）
- 类别：正确性
- 证据：registryWriteValues 返回值被忽略（自启写、Software\AuraDSP 写），标记恒 true。全新安装回滚时 deleteRunValue 会删除 Run\AuraDSP——若该值是用户此前手动设置且本次写入实际失败，等于误删用户配置；registryWritten 同理触发整键删除。覆盖安装有快照保护，全新安装没有写前快照。
- 影响：回滚扩大破坏面，与 INS-2/INS-7 的保守口径相悖。
- 建议：标记只在写成功时置位；全新安装写自启/注册表前也做快照，回滚按快照恢复而非整删。
- 需裁定：否

### INS-59 [中] 退出后清理脚本对目录型 leftover 无 -Recurse 会在隐藏窗口挂起；提权且无 session 时 leftover 被静默丢弃（原 C-15）
- 位置：wizard/lib/src/engine/cleanup_policy.dart:14-34；wizard/lib/src/app.dart:807-833（_closeWindow，本轮改动）
- 类别：正确性
- 证据：leftovers 可含目录（卸载 dataRoots 整目录失败时入列，install_engine.dart:1486-1489），脚本 Remove-Item -Force 无 -Recurse 对非空目录触发确认提示，隐藏 PowerShell 无 -NonInteractive，将无限等待（bootstrapper 侧 10 秒后强扫 session，但脚本进程本身残留）。另本轮条件 `session.isNotEmpty || (!isElevated() && leftovers.isNotEmpty)` 使提权且 session 为空时 leftover 完全不清理且无提示；session 非空时脚本写进受保护 session 以管理员运行、递归删 session，与 bootstrapper 的最终清扫竞态（脚本 Start-Sleep 2 + 重试最长约 6 秒，bootstrapper 等 10 秒，余量薄）。
- 影响：隐藏进程残留/清理不彻底，用户无感知。
- 建议：脚本加 -Recurse（目录型）并以 -NonInteractive 启动；提权无 session 时把脚本落到受保护位置或明确记警告；bootstrapper 等待改为等脚本进程而非固定轮询。
- 需裁定：否

### INS-60 [中] 提权校验只认 --elevated 标志不认令牌，setupExe 位置在提权时未限定于受保护 session（原 C-16）
- 位置：wizard/lib/src/args.dart:66-105（validateProtectedSession）；wizard/lib/main.dart:13-15；wizard/lib/src/engine/install_engine.dart:472、580-600
- 类别：安全
- 证据：validateProtectedSession 在 elevated 标志缺失时直接返回，即使进程令牌已提权（用户右键以管理员运行提取出的 auradsp_setup.exe、或第三方以管理员启动向导并传任意 --setup-exe/--payload-off/--payload-sha256）。payload 摘要与 wizard_manifest 绑定校验只证明两者自洽，不证明来源；setupExe 即使带 --elevated 也不校验其位于 protectedSession 内（bootstrapper 正常传 setup-image.exe，但向导侧无第二道门）。main 中校验抛错未捕获，进程以未处理异常退出、无用户可见说明（失败关闭但不可诊断）。
- 影响：提权执行入口的信任锚只在 bootstrapper 一侧，向导本体可被直接当提权安装器驱动（需用户同意 UAC 或已是管理员会话，故中）。
- 建议：令牌提权且 mode/install 涉及特权步时强制要求 protectedSession 校验；校验 setupExe 归一后位于 protectedSession 内；main 捕获校验异常给出明确错误框后退出。
- 需裁定：否

### INS-61 [中] 卸载数据根整目录递归删除不查 reparse，安装目录内链接实体不清理（原 C-17）

**【2026-12-13 复核】存疑 → 确认（降为低）**：「数据根被预置为 junction 即误删目标」不成立——所钉 Dart SDK 3.13.7 的文档契约：递归删除不跟随链接、只删链接本身（`io/directory.dart:289-292`）。成立的只有「链接残留」半：卸载枚举只处理 File/Directory，Link 实体永不删除（`install_engine.dart:1570-1571`、`:1671-1689`）。未修；修法：枚举补 `Link` 分支。未做 Windows 运行时验证。取证见 `verify-doubtful-25-2026-12-13.md`。


**【2026-12-13 已修复】**「链接残留」半：`install_engine.dart` 的卸载枚举 `Directory.list(recursive: true, followLinks: false)` 补 `Link` 分支，新增静态 `deleteUninstallEntries`（保留判定沿用 `shouldPreserveOnUninstall` / `classifyUninstallPath`，350 ms × 4 次重试），`_pruneEmptyDirs` 提为公开静态 `pruneEmptyDirs`。Windows 运行时验证补上（原缺）：`wizard_logic_test.dart` 新增 5 例——junction 删除而目标完好、目录符号链接与文件符号链接、随包链接恒删而 keepData 下的用户链接保留、INS-3 的 driver/ 链接保留、数据根递归删除不跟随 junction（SDK 契约实测）。向导全量 112/112、analyze 0；两条变异（只收 File、跟随链接删目标内容）各变红。

- 位置：wizard/lib/src/engine/install_engine.dart:1478-1495（dataRoots delete recursive）、1433-1476（枚举删文件）、1508-1526（_pruneEmptyDirs）
- 类别：安全
- 证据：%APPDATA%\AuraDSP / %LOCALAPPDATA%\AuraDSP 若被预置为 junction 指向其它目录，keepData=false 时 Directory.delete(recursive:true) 会跟随删除目标内容（提权卸载时权限放大）；删除前不查 Link/reparse。反之安装目录枚举 followLinks:false 且只处理 File，符号链接/junction 实体永不删除，_pruneEmptyDirs 只删 Directory，根目录删不掉且静默，留下指向外部的链接残骸。
- 影响：数据误删（需预置链接）与卸载残留并存。
- 建议：递归删除前以 FileSystemEntity.type(followLinks:false) 判定，链接只删链接本身；枚举删除补 Link 分支。
- 需裁定：否

### INS-62 [中] 解压目标父目录链不查 junction，词法 isWithin 挡不住链接重定向（原 C-18）
- 位置：wizard/lib/src/engine/payload.dart:340-365（targetPath 校验与 parent.create）；wizard/lib/src/engine/install_engine.dart:555-575（备份写）、1190-1200（_restoreBackup）
- 类别：安全
- 证据：extractPayload 只做词法归一+isWithin，target.parent.create(recursive:true) 与写文件均跟随已有 junction/symlink。用户选定的安装目录若预置 driver\ 等子目录 junction 指向系统目录，提权解压即把载荷写到目录外（覆盖同名文件）。备份/恢复写同理。payload 条目本身已防穿越，缺的是目标侧链接检查。
- 影响：提权任意位置文件覆盖（需预置链接+用户选该目录并提权）。
- 建议：写前逐级检查已存在父目录非 reparse（或最终路径 GetFinalPathNameByHandle 复核在安装根内）；发现链接失败关闭或先删链接再建真目录。
- 需裁定：否

### INS-63 [低] isElevated 泄漏令牌句柄；registryWriteValues 静默吞不支持类型与整数截断（原 C-19）
- 位置：wizard/lib/src/engine/win32.dart:25-44、320-365
- 类别：内存安全
- 证据：OpenProcessToken 成功后从不 CloseHandle(token.value)，finally 只释放 calloc 内存；isElevated 被 UI 构建与引擎多处调用（app.dart:1244 在 build 路径），句柄持续累积。registryWriteValues 对非 String/int 值静默跳过且 ok 保持 true，int 超 32 位被 Uint32 截断无提示；forEach 抛错时 hKey 不关闭。
- 影响：长会话句柄泄漏；注册表写「成功」假象。
- 建议：补 CloseHandle；不支持类型置 ok=false，int 做范围检查；hKey 关闭移入 finally。
- 需裁定：否

### INS-64 [低] WMI 探针替换后 parseProcessPaths/kGuardedImages 成死代码，注释仍称 tasklist/WMI（原 C-20）
- 位置：wizard/lib/src/engine/win32.dart:2、445-470、475-478
- 类别：死代码与冗余
- 证据：guardedPids 已改原生枚举，parseProcessPaths 与 kGuardedImages 仅剩单测引用；文件头注释仍写「进程守卫（tasklist/taskkill）」，ownedProcessPids 注释仍称以 Win32_Process.ExecutablePath 为准。死代码保留了「按名过滤」的旧心智模型，易误导后续维护者以为仍有名字白名单（实际守卫范围是安装目录下任意进程，含用户自放程序——closeGuardedProcesses 会强杀之，口径需知悉）。
- 影响：维护陷阱；守卫语义变化未在注释/文案明示。
- 建议：删除死代码与过期注释，或明确标注仅测试保留；注释写清现行语义为「路径属安装目录即守卫对象」。
- 需裁定：否

### INS-65 [低] runner 模板残留：WM_FONTCHANGE 空指针、GetMessage -1 死循环、互斥体可被抢占且仅会话级（原 C-21）
- 位置：wizard/windows/runner/flutter_window.cpp:57-64；main.cpp:36-91；win32_window.cpp:170-196
- 类别：正确性
- 证据：MessageHandler 的 WM_FONTCHANGE 分支未判 flutter_controller_ 为空（OnDestroy 置空后若再收消息即崩，存疑可达性）；GetMessage 返回 -1 时 while 条件为真，错误时忙循环；单实例互斥体名固定且默认 DACL，同会话任意进程可预创建抢占使 Setup 恒报「已在运行」，且无 Global\ 前缀，快速用户切换/RDP 多会话下可双开向导写同一安装目录。Destroy 多次调用 OnDestroy 靠空判兜底。
- 影响：极端时序崩溃/挂死；单实例保证强度有限。
- 建议：补空判与 GetMessage>0 判断；互斥体加 Global\ 并设显式 DACL，或接受现状并在注释登记。
- 需裁定：否

### INS-66 [低] 版本与清单一致性小项：bootstrapper 版本硬编码 0.1.0、models 强转抛 TypeError、相对安装目录不拦截（原 C-22）
- 位置：bootstrapper/bootstrapper.rc:9-26、bootstrapper.manifest:3；wizard/pubspec.yaml:4；wizard/lib/src/engine/models.dart:62-85、140-165；wizard/lib/src/engine/update_policy.dart:16-31
- 类别：契约一致性
- 证据：bootstrapper 的 FILEVERSION/manifest 恒 0.1.0.0，与 wizard pubspec 0.1.0 及发行版本无联动，Setup 本体属性页版本将与实际发行脱节。InstallOptions/InstallManifest.fromJson 对缺失/错型字段用 as 强转抛 TypeError 而非 FormatException，resume 恢复路径靠外层 catch 兜底、错误信息不指字段。normalizeInstallDir 对相对路径（如 `foo`、`..\x`）只补 AuraDSP 尾段不转绝对，安装目录可相对向导 cwd 解析，清单里存相对路径后卸载语义漂移。
- 影响：诊断与一致性卫生问题。
- 建议：打包时注入 bootstrapper 版本；fromJson 统一字段校验抛 FormatException；normalizeInstallDir 拒绝或绝对化相对路径。
- 需裁定：否

### INS-67 [高] validate_files 对空集/未知文件名返回无问题，post_check 可假绿（原 D-01）
- 位置：installer/packkit/android/artifacts.py:269-282；installer/packkit/android/release_plan.py:178-183
- 类别：契约一致性/测试缺口
- 证据：`validate_files` 按交付名反查模式，未知名字 `continue` 静默跳过；实证 `validate_files([], …) == []`、`validate_files([random.apk], …) == []`。`AndroidPlan.post_check` 直接以其返回值判失败，故交付文件缺件/改名到不认识时自检通过。分区内无任何测试调用 `validate_files`/`post_check`（grep 零命中）。
- 影响：发布自检是「归集后交付名文件」最后一道结构门（projectM 桥、ABI、对齐都在此复验）；文件集本身错了却报绿，等于整门失效。
- 建议：`validate_files` 对未知文件与期望模式缺件都报 problem（或由 post_check 先断言五模式齐备再校验）；补空集/未知/缺一模式三用例。
- 需裁定：否

### INS-68 [高] verify_apk 工具 rc=0 但无证书输出时判「正式签名」，且验签函数零单测（原 D-02）
- 位置：installer/packkit/android/signing.py:156-175（describe:205-215）；installer/tests/test_android_pack_unit.py:293-308
- 类别：安全/测试缺口
- 证据：实证以 `python -c pass` 冒充 apksigner（rc=0、空输出）→ `SignatureInfo(ok=True, debug=False, dn='', sha256='')`，`describe` 输出「正式签名 正式证书」。即只认退出码、不要求 DN/摘要在场。`verify_aab` 同理只查 rc 与 "jar is unsigned" 字样。分区测试只测 `signing_env_status/detail`，`verify_apk/verify_aab/find_apksigner/find_jarsigner` 无一用例；`find_apksigner` 还有 jar 在场但无 java 时直接返回 None、不回退 PATH 上 apksigner 的顺序问题（signing.py:119-138，与模块头「jar → PATH」口径不符）。
- 影响：工具被劫持/版本输出格式变化/空输出时，未签名或 debug 包会被清单记为正式签名——正是签名报告要防的误判。密钥本身不打印、不落盘这一点实现与测试均无问题（env 只报缺失名）。
- 建议：rc=0 后必须解析到 DN 与 SHA-256 才 `ok=True`（AAB 至少 DN 或明确 verified 字样）；用假工具脚本补 rc≠0/空输出/debug DN/正式 DN 四态单测；find_apksigner 无 java 时继续试 PATH。
- 需裁定：否

### INS-69 [高] APK/KSU 夹具由被测常量自生成，projectM 缺桥拒包未被钉死（原 D-03）
- 位置：installer/tests/test_android_pack_unit.py:66-96（make_apk/make_aab/make_ksu）
- 类别：测试缺口
- 证据：`make_apk(libs=artifacts.REQUIRED_LIBS)`、`make_aab` 遍历 `REQUIRED_LIBS`、`make_ksu` 遍历 `KSU_REQUIRED_ENTRIES`。若有人从 `REQUIRED_LIBS` 删掉 `libauradsp_projectm_bridge.so`（或从 KSU 清单删一条），夹具同步变小、全部断言照常绿——「缺桥拒包」铁律在 Android 侧没有任何字面量断言守着。现有「缺 .so」用例只留 engine、断言 audio 缺失，也不点名桥。对比同文件命名断言是字面量钉死的，做法不一致。
- 影响：关键路径假绿：桥从必需清单消失时 CI 无感，发行包可缺 MilkDrop 桥。
- 建议：加字面量断言 `REQUIRED_LIBS == (engine, audio, projectm_bridge)` 与 `KSU_REQUIRED_ENTRIES` 全表；再加「只缺桥」单点用例。
- 需裁定：否

### INS-70 [高] 提权完整性套件整套 SKIP 返回 0，CI 假绿且耦合过粗（原 D-04）
- 位置：installer/tests/test_setup_elevation_integrity.py:945-966
- 类别：测试缺口/平台条件
- 证据：非 Windows 直接 `return 0`；Windows 上缺 cmake **或** flutter 任一也整套 SKIP 返回 0——缺 flutter 时连不需要 flutter 的 native harness 都不跑，缺 cmake 时连 Dart 行为测试都不跑。本机（Linux）实跑即 SKIP rc=0。workflow 注释明示接受此口径（windows-installer.yml 提权步），故 CI 绿不能证明该套件真跑过；工具链一旦在 runner 上消失，提权通道回归证据静默归零。
- 影响：resume SHA256 钉定、保护 session、验签竞态等安全回归的唯一行为证据可无声失效。
- 建议：CI 环境下 SKIP 应失败（加 `--require` 或环境变量把 SKIP 升 FAIL）；native 与 Dart 两段分别判工具、互不连坐；Dart 段逻辑多为平台无关，可在 Linux 也跑。
- 需裁定：是（CI 口径是否接受 SKIP 绿）

### INS-71 [高] check_ksu_zip 对 module.prop 缺 version/versionCode 放行（原 D-05）
- 位置：installer/packkit/android/artifacts.py:199-228
- 类别：正确性/契约一致性
- 证据：版本比对写成 `if version and version != expected`、`if code and code != expected`；实证 module.prop 只有 `id=x`、其余条目齐备的 zip → `check_ksu_zip(...) == []`。与模块头「module.prop 版本与打包上下文一致」契约不符。测试夹具恒写两键，只测了值不匹配、没测键缺失。
- 影响：版本信息损坏的 KSU 模块可通过打包校验与 post_check，刷入后版本线不可追溯。
- 建议：键缺失/为空即 problem；补缺键、空值、重复键用例。
- 需裁定：否

### INS-72 [高] 提权 harness 的坏 ACL 分支是死代码，验签 mock 恒成功恒对指纹（原 D-06）
- 位置：installer/tests/test_setup_elevation_integrity.py:230-245、273-287、343-432（test_native_elevation）
- 类别：安全/测试缺口
- 证据：`TestGetSecurityInfo` 备有 `existing-bad-owner`/`existing-extra-ace` 两种既有保护根 SDDL，但 `run_case(root_mode=…)` 实际只传过 `reparse-root`/`reparse-session`/`new`，两分支从未执行——「预置同名保护根 + 坏 owner/多余 ACE 应拒绝」这条预置攻击面无行为证据。`TestWinVerifyTrust` 恒返回 ERROR_SUCCESS、证书指纹恒等于 trusted 头，错误发布者/验签失败/无签名者三态从未测；signed_gate 只测了「未签名构建无测试宏失败关闭」。`TestSetNamedSecurityInfoW` 恒成功且只数调用次数，真实 ACL 是否落盘从不回读（GetSecurityInfo 返回罐装 SDDL）。resume 钉定本身覆盖较好：摘要不符、参数缺失均有 native 用例（:407-421），但畸形摘要（非 hex/长度不对/大写）与 resume 文件缺失/被换成目录未测；Dart 侧写状态+算摘要只靠源码 grep（:915-932），不验「写入文件内容 == 被钉摘要的原文」。
- 影响：提权通道最关键的失败关闭面（坏 ACL 预置、错发布者）只有实现、无回归证据，改坏了 CI 仍绿。
- 建议：把两个 existing-* root_mode 接进用例；给 verify mock 加失败/错指纹模式；补畸形 resume 摘要用例；Dart 侧改为行为断言或至少断言同一变量贯穿写文件与算摘要。
- 需裁定：否

### INS-73 [中] resolve_apk 硬编码 v0.1.0 split 名，版本升级后静默装错包（原 D-07）
- 位置：installer/packkit/android/deploy.py:144-162；installer/tests/test_android_deploy_unit.py:115-135
- 类别：正确性/契约一致性
- 证据：按 ABI 命中写死 `AuraDSP-v0.1.0-android-{abi}.apk`，与 naming 单一真相源脱节。版本一升，split 永不命中，回落到 `AuraDSP-*-android-universal.apk`/`AuraDSP-*-android-*.apk` 按 mtime 取最新——dist 里留有旧版 universal 时会装旧版且无任何提示。测试夹具恰好全是 v0.1.0，把硬编码掩盖成契约。
- 影响：真机部署装错版本，验收结论作废且不易察觉。
- 建议：split 名由 naming/版本解析生成或用 glob 按 ABI 后缀匹配并校验版本一致；测试夹具改用非 0.1.0 版本。
- 需裁定：否

### INS-74 [中] 驱动 .cat 签名门测试只覆盖单 cat Valid，r52 相关面未测（原 D-08）
- 位置：installer/tests/test_packkit_unit.py:343-393
- 类别：测试缺口
- 证据：`test_driver_signature_gate` 只测非 Windows 失败关闭、warn-only 绕过、缺 .cat、单 cat `("Valid","A"*40)` 通过。被测实现（packkit/windows/signing.py:82 起）还有多 cat 逐只验、Status≠Valid 时须 .cer 在场且指纹一致、.cer 缺失只警告等分支，分区内无一用例。fixture 侧（test_pack_fixture.py:124,167-177）全模式带 `--allow-unsigned-driver`，未签名拒绝断言仅 win32 跑、非 Windows 打印 SKIP 后仍 ALL PASS。
- 影响：.cat 签名者是 r52 事故后必查项；多 cat 漏验/装错 .cer 的回归无证据拦截。
- 建议：mock authenticode_info 补第二只 cat 未签名、UnknownError+.cer 指纹不符/相符三用例。
- 需裁定：否

### INS-75 [中] ELF 解析对畸形 phentsize 抛未捕获 struct.error（原 D-09）
- 位置：installer/packkit/android/artifacts.py:72-110、113-121
- 类别：错误处理/内存安全
- 证据：`elf_load_alignments` 不校验 phentsize 下限；实证 ELF64 phentsize=8 时在读 p_align 处抛 `struct.error`，而 `_check_elf_entry` 只捕获 ValueError/KeyError/BadZipFile——畸形 .so 让校验以 traceback 崩掉而非报 problem（失败关闭但不可诊断，且 post_check 同样崩）。phnum 扩展编号（PN_XNUM）、大端、phoff 指向文件尾等畸形形态测试均未覆盖，只测了非 ELF 与截断头。
- 影响：产物损坏时打包错误信息误导排查；属健壮性缺口非放行漏洞。
- 建议：校验 phentsize ≥ 期望值、捕获 struct.error 转 ValueError；补畸形 phdr 用例。
- 需裁定：否

### INS-76 [中] check_aab 不查多余 ABI，与 check_apk 口径不一致（原 D-10）
- 位置：installer/packkit/android/artifacts.py:140-186
- 类别：契约一致性/测试缺口
- 证据：APK 有 extra ABI 拒绝（universal 显式放行），AAB 只查 missing、不查 extra，且 `_check_libs` 只查期望 ABI——AAB 里多出的 x86_64 等 ABI 的 .so 不做必需库与 16KB 对齐校验。测试只覆盖 AAB 缺 ABI 与低对齐。
- 影响：AAB 多带未校验 ABI 库可过门，与「发行只覆盖两个 ABI」口径漂移。
- 建议：AAB 同步 extra 检查（或注明有意放行并测之）。
- 需裁定：是（AAB 是否允许额外 ABI）

### INS-77 [中] deploy 单测未接任何 CI，解锁/主流程行为无分区内证据（原 D-11）
- 位置：installer/tests/test_android_deploy_unit.py（全文）；installer/packkit/android/deploy.py:650-914
- 类别：测试缺口
- 证据：grep 全部 workflow 与 test/runner.py，`test_android_deploy_unit.py` 只出现在 installer/android/README.md 的手跑说明里，无 CI 接线——改 deploy 纯函数 CI 不跑。且该文件只测纯函数区：`cmd_unlock`（stdin 注入/回退/轮询）、`Adb.inject`、`resolve_unlock_secret`、`main` 的动作组合与退出码、`cmd_list_devices` 均无行为用例（unlock 纯逻辑与 wait_boot 由分区外 smoke 覆盖，交叉引用不计本分区）。`main` 中解锁失败但后续动作成功时退出码被动作结果覆盖（deploy.py:893-914），`cmd_list_devices` 忽略 adb 退出码恒 return 0（:802-810），`module_id` 解析失败时硬编码回退 `auradsp_jdsp` 静默探错模块（:888，与 cmd_uninstall_module 的失败关闭不一致）——三处都无测试钉口径。
- 影响：部署工具的失败信号可被吞，自动化调用方误判成功。
- 建议：把 deploy 单测接进 ci.yml（与 android pack 单测同 job）；给 cmd_unlock/main/list-devices 补注入式假 Adb 用例；三处口径先裁定再钉测试。
- 需裁定：是（退出码/回退口径）

### INS-78 [中] cmd_unlock stdin 失败回退 argv 重输凭据，尝试次数与明文面未测（原 D-12）
- 位置：installer/packkit/android/deploy.py:677-705；installer/packkit/android/unlock.py:178-214
- 类别：安全/测试缺口
- 证据：stdin 通道未解锁即整套 plan 以 argv 通道重跑，凭据进本机进程列表（已有告警）且等于第二次输入尝试——若 stdin 实际已键入但轮询误判未解锁，重输会把 PIN 拼长/多耗一次锁屏尝试。状态 `unknown` 时也直接注入（:650-665），设备其实已解锁时 `input text` 会打进前台应用。分区内无 cmd_unlock 用例验证回退只发生一次、告警必达、已解锁绝不注入（后者靠 parse_lock_state 纯函数间接保证）。
- 影响：锁屏尝试计数与凭据暴露面是部署安全口径核心，目前只有代码注释、无回归证据。
- 建议：假 Adb 注入 lock_dumps/inject，断言回退次数、argv 通道告警、unknown 注入策略。
- 需裁定：是（unknown 是否注入）

### INS-79 [中] wait_boot 离线证据漏 adb 真实报错格式（原 D-13）
- 位置：installer/packkit/android/deploy.py:510-517
- 类别：正确性/测试缺口
- 证据：`_offline_evidence` 认 `device not found` 子串，但 adb get-state 对已消失设备的真实输出是 `error: device '<serial>' not found`，不含该子串；`error: closed` 也不认。无 boot id 基线时若断连只以这种格式出现，restart_seen 永不置位，设备回来后 boot_completed=1 也不接受、直至超时误报失败。分区外 smoke 用字面 `offline` 注入，未覆盖真实格式；本分区 deploy 单测根本不测 wait_boot。
- 影响：重启等待假阴性，部署流程误判模块未生效。
- 建议：证据匹配放宽到 `not found`/`error:` 前缀等真实格式并补用例（存疑：各 adb 版本文案以实测为准）。
- 需裁定：否

### INS-80 [中] pack fixture 依赖 PATH 中 flutter 且失败级联，部分 PASS 来自半成品副作用（原 D-14）
- 位置：installer/windows/tests/test_pack_fixture.py:1-10、186-205
- 类别：平台条件/测试缺口
- 证据：文件头宣称「平台无关，CI 与本地共用」，实际 staging/portable 模式需要 flutter 在 PATH 生成 defaults/。本机无 flutter 实跑：staging exit 0 两条 FAIL，但「staging 含 driver/…」八条全 PASS（资产在报错前已复制，半成品副作用冒充成功证据），随后 portable core 的 `read_zip` 未做存在性守卫直接 FileNotFoundError traceback，后半套（addons 合并、哈希对账、setup verify、错误路径）全部没跑、FAILURES 清单也不打印。产物名还硬编码 v0.1.0（多处），版本升级即整套假红。
- 影响：环境不齐时既假红又假绿，且一次失败掩盖后续全部断言。
- 建议：开头预检 flutter，缺失则整套明确 SKIP 或 FAIL 并说明；read_zip 前守卫存在性记 FAIL 继续；版本名由 resolve_version 推导。
- 需裁定：否

### INS-81 [中] 四件哈希证据不足：delivery 只测三件且清单只数行数（原 D-15）
- 位置：installer/tests/test_packkit_unit.py:131-167、97-125；installer/tests/test_android_pack_unit.py:261-288
- 类别：测试缺口
- 证据：`test_delivery` 标题「四件按交付名落位」实际只有 setup/driver/portable 三件，`write_sums` 只断言文件存在与 3 行，不断言每行摘要等于对应文件内容；`test_hashing` 的期望值取自被测 `sha256_file` 本身（自引用），全分区无已知向量（如 sha256("alpha") 字面量）钉哈希实现。Android 侧 SHA256SUMS 只验排序/小写/无 CRLF，不断言摘要值。fixture 侧 SHA256SUMS 只验含文件名与无 CR（test_pack_fixture.py:296-303），资源包哈希对账倒是独立计算的（:237-255，做法正确）。
- 影响：「四件哈希」铁律的清单内容正确性没有独立证据，摘要写错/串行可全绿。
- 建议：delivery 补第四件并逐行以 hashlib 独立复算比对；加已知向量断言。
- 需裁定：否

### INS-82 [中] Android cli --what-if 门禁 FAIL 仍 rc=0；验签在复制之后失败留半成品（原 D-16）
**【2026-12-28 已修：`--what-if` 有 FAIL 门时退出码 2（仍只读，不构建不复制不写清单），`release_plan.run_pack(what_if=True)` 的 check=True 从此拿得到失败信号；验签移到复制之前、对源产物做，签名描述按模式返回、落清单时换算成交付名——验签失败不再留下「新产物 + 旧清单」。`main` 级行为测试 7 项，换回旧实现 2 项关键断言全红】**
- 位置：installer/packkit/android/cli.py:145-210
- 类别：错误处理/契约一致性
- 证据：what-if 打印门禁后无条件 `return 0`，哪怕有 FAIL 门——release_plan.run_pack(what_if) 以 check=True 调它也拿不到失败信号，what-if 不能当门禁用。正常路径先 `copy_artifacts` 再 `_signature_report`，验签失败时新产物已落 out 目录、SHA256SUMS/manifest 未更新，目录里是「新产物 + 旧清单」的混合态。cli.main 与 release_plan.post_check/collect/expected_artifacts 分区内均无行为测试（只测 parse_args 与 tier 归一）。
- 影响：半成品目录可能被后续步骤当交付物取走；what-if 假绿误导编排判断。
- 建议：what-if 有 FAIL 时非零退出（或明确文档化只读推演语义）；验签前移至复制前对源文件做，或失败时清理/标记 out 目录；补 main 级假产物用例。
- 需裁定：是（what-if 语义）

### INS-83 [中] wizard 进程枚举测试空表也过，INS-9 非 Windows 记 PASS 而非 SKIP（原 D-17）
- 位置：installer/windows/custom_installer/wizard/test/wizard_logic_test.dart:830-842、1053-1075
- 类别：测试缺口/平台条件
- 证据：新增「原生进程枚举」用例只断言返回 Map、每项 pid>4 且路径非空、对不存在目录 owned 为空——`nativeProcessPaths()` 若恒返回空表（枚举全坏）三条全过，不验至少能枚举到自身进程。INS-9 只读预检用例在非 Windows 时 `return` 直接结束，计为通过而非 skip（同文件驱动进程树用例用了正经 `skip: !Platform.isWindows`，:1432）。app_flow_test 整体质量较好（提权拒绝/重试/降级范围/损坏 resume 失败关闭均有行为断言），但 `_wizard` 夹具 payloadSha256 为空、payloadFiles 为空，流程测试不触载荷完整性面（由 elevation Dart 探针补，见 D-04/D-06）。
- 影响：进程守卫枚举坏掉时向导可能误杀/漏杀而测试全绿；平台跳过被记成通过污染覆盖统计。
- 建议：断言枚举结果含当前 pid 或非空；INS-9 改 `skip:` 标注。
- 需裁定：否

### INS-84 [中] KSU zip 命名测试用 vv 前缀假格式，真实产物名未钉（原 D-18）
- 位置：installer/tests/test_android_pack_unit.py:226-259；installer/packkit/android/artifacts.py:189-196
- 类别：契约一致性
- 证据：近期改动把 KSU 源名改为 `AuaraDSP_Engine_v<version>.zip`（与 build_module.py 对齐），但测试 prop version 用 `v0.5.8`（自带 v），夹具文件名成 `AuaraDSP_Engine_vv0.5.8.zip` 并注释「与实现一致」；真实 module.prop 是 `version=0.1.0`（无 v），真实产物 `AuaraDSP_Engine_v0.1.0.zip` 从未被断言。命名测试里 module_version 又用无 v 的 `0.5.8`，两处夹具口径互相矛盾。若日后有人给 ksu_zip_path 加 strip-v「修复」，测试反而会红、真实路径却变对——测试钉的是假契约。
- 影响：KSU 归集路径回归只能靠真机/真打包发现。
- 建议：夹具 prop 改真实格式（无 v），字面量断言 `ksu_zip_path({"version":"0.1.0"})` 文件名。
- 需裁定：否

### INS-85 [低] packkit 单测 Mock 自动属性掩盖少传参，版本测试同义反复（原 D-19）
- 位置：installer/tests/test_packkit_unit.py:297-341、285-294
- 类别：测试缺口
- 证据：`installer_configure_args` 的 args 用裸 `mock.Mock(...)`，被测代码若新读一个未传属性，Mock 自动造出真值对象而非报错，少传参/改名不红。`test_version` 读真实仓库版本再断言 tag==v+version、full==version.build，期望与被测同源派生，只能抓格式崩、抓不了版本值本身写错，且与仓库当前版本耦合。`test_signer_thumbprint_failures` 只查 PS 命令串不含口令，不查口令经 extra_env 传递的接线，畸形指纹（非 40 hex）拒绝路径未测。
- 影响：维护陷阱级假绿。
- 建议：Mock 改 `spec=` 或 SimpleNamespace 显式字段；补畸形指纹与 extra_env 断言。
- 需裁定：否

### INS-86 [低] elevation run_case 位置参数填充污染 harness 语义，Dart 探针写进仓库（原 D-20）
- 位置：installer/tests/test_setup_elevation_integrity.py:389-432、933-942
- 类别：死代码与冗余/维护陷阱
- 证据：run_case 靠补 `-` 对齐 argv 位置：常规用例 argv[7] 被填 `-` 使 `g_root_mode="-"`（非 "new"），argv[8] 恒存在使 harness `g_replace_after_verify` 恒真、replacement=`-`（仅 verify_race mock 里尝试 MoveFileEx("-") 失败，无害但语义已漂移，日后加 root_mode 判断易踩）。Dart 探针写入仓库 `wizard/test/_task3_elevation_integrity_test.dart` 再删除：与并行 flutter test 互相可见、进程被杀时留脏文件、同名既有文件会被覆盖后删掉。
- 影响：卫生与可维护性；探针残留会污染后续 flutter test 结果。
- 建议：harness 改具名参数或显式传全位置；探针写临时目录并以路径传给 flutter test。
- 需裁定：否

### INS-87 [低] 多数 Python 测试无 per-test 隔离，一处异常吞掉后续断言（原 D-21）
- 位置：installer/tests/test_packkit_unit.py:497-506、test_packkit_linux_unit.py:262-273、test_android_pack_unit.py:350-367、test_android_deploy_unit.py:248-266
- 类别：测试缺口
- 证据：main 顺序直跑各 test_*，任一抛异常即 traceback 终止，FAILURES 汇总不打印、后续用例不跑（D-14 的 fixture 级联是实证）。release_atomic 的 main 有 per-test try/except，是正确范式但未推广。linux 单测权限断言非 POSIX 记 SKIP 并在末尾汇报，口径较好；但 `test_tools_pins` 读真实钉版表、`test_deb_meta` 断言真实维护者邮箱等与仓库内容耦合，属有意钉版可接受。
- 影响：一次回归掩盖同文件其它回归，CI 信号变粗。
- 建议：统一 per-test 捕获并继续，末尾汇总。
- 需裁定：否

### INS-88 [低] perf_widgets 只断言存活且全局冻结开关跨用例污染（原 D-22）
- 位置：installer/windows/custom_installer/wizard/test/perf_widgets_test.dart:14-46
- 类别：测试缺口
- 证据：文件头明示只保证不崩、视觉数值不测，属有意口径；但第二用例直接改全局 `auroraFrozen.value` 且首行才复位，第一用例若中途失败或用例顺序变化，状态污染后续。步进部件只断言 spinner 在场，不验进度值推进/定时器周期。
- 影响：低，卫生级。
- 建议：addTearDown 复位冻结开关。
- 需裁定：否

### INS-89 [高] 「Per-User 免 UAC」与默认勾选双驱动矛盾：默认安装必提权（原 E-04）
- 位置：installer/docs/02_windows_installer_design.md:84-93；installer/windows/custom_installer/README.md:13 + installer/windows/custom_installer/wizard/lib/src/engine/install_engine.dart:26-27（installNeedsElevation = allUsers||asio||vaio），双驱动默认勾选见 installer/windows/README.md:61
- 类别：契约一致性
- 证据：02 称普通权限启动装到 LOCALAPPDATA「不需要 UAC 弹窗即可完成安装」，但默认 asio+vaio 勾选使每次默认安装都请求 UAC；只有取消双驱动才免提权，文档未写此条件。windows README §6 口径正确（勾选才提权），与 02/custom README 冲突。影响：误导用户与验收预期（以为免提权是默认路径）。建议：02 与 custom README 改为条件式表述。需裁定：否

### INS-90 [中] --allow-unsigned-driver 降级开关未见于任何分区文档，07 声称签名门仅 staging 降级（原 E-05）
- 位置：installer/docs/07_*.md:124-135（签名门表：拒绝打包，staging 降级警告）+ installer/packkit/windows/cli.py:53-55、modes.py:53、payload.py:41-42（driver/portable/setup 均可被该开关降级为警告）
- 类别：契约一致性
- 证据：开关 help 自注「仅供 fixture、发行严禁」，但文档从未登记其存在与禁令；操作者从 --help 发现后无文档约束。另 07 称「.cat 必须 Valid」，代码 signing.py:119-141 实际允许非 Valid（UnknownError）+ 随包 .cer 指纹背书放行，且该分支不设 signer_thumb、后续 .cer 一致性段跳过——口径比文档宽。建议：07 登记开关禁令并订正 Valid 口径为「Valid 或测试证书背书」。需裁定：否

### INS-91 [中] KSU 模块产物名双口径：文档 AuraDSP-KSU-… 与模块源产物 AuaraDSP_Engine_… 并存，deploy 只认前者（原 E-06）
- 位置：installer/docs/01_distribution_architecture.md:71（AuaraDSP_Engine_v{版本}.zip）vs :93,109、04:20、android/README.md:40、installer/README.md:83（AuraDSP-KSU-v…-code…）+ installer/packkit/naming.py:150-156（交付名后者）、packkit/android/artifacts.py:189-196（源 zip 前者，含 Auara 拼写）、deploy.py:165-170（只 glob AuraDSP-KSU-*.zip）
- 类别：契约一致性
- 证据：01 同页自相矛盾且未解释源名→交付名改名；手工拿 build_module 产物去 deploy --flash-module（不带 --zip）会找不到。建议：01/android README 明示两名关系与改名点；Auara 拼写若为历史包名须注明勿改。需裁定：是（拼写保留与否）

### INS-92 [中] Android 产物落点三口径：dist/ 根 vs dist/android/ vs deliver-rNN（原 E-07）
- 位置：installer/docs/04_mobile_macos_spec.md:16-20（dist/*.apk）、installer/README.md:80-83（dist/）vs 04:50-51、android/README.md:32（dist/android/，release 归集 deliver-rNN）+ installer/packkit/android/cli.py:33（默认 ANDROID_DIST_DIR=dist/android）
- 类别：契约一致性
- 证据：照 04 产物矩阵或 installer README 去 dist/ 根找 APK/AAB 会扑空。建议：统一为 dist/android 并注明 release 归集。需裁定：否

### INS-93 [中] 01 §5 CI 矩阵与现实不符：不存在的 package-* job、macos pack.sh、ubuntu-22.04（原 E-08）
**【2026-12-28 文档部分已修：01 §5 改写为仓库里实际存在的工作流（`windows-installer.yml`／`linux-pack.yml` 的 fixture 级打包冒烟、`ci.yml` 的两个 App 构建 job），明示 tag 触发的正式打包、macOS 打包与汇集发布 job 尚未自动化；正式产物经 `installer/release.py` 编排。glibc 2.35 基线是否强制（CI 用 ubuntu-latest、deb 却写 `libc6>=2.35`）仍待裁定，见待处理列表 §1.3】**

- 位置：installer/docs/01_distribution_architecture.md:163-171 + .github/workflows/ci.yml:29-446（11 job 为 gate/build/smoke 等，无 package-windows/linux/macos/release-publish；linux 构建 ubuntu-latest）、installer/macos/ 仅 README.md（无 pack.sh）
- 类别：契约一致性
- 证据：矩阵以「后续」起头但表格写成既定流水线，且 package-android 行把 J9 说成打包 job；03 §1 的 Ubuntu 22.04/glibc 2.35 基线在 CI（ubuntu-latest）与 packkit/linux/build.py 均无强制，deb Depends 却写 libc6>=2.35。影响：误以为标签推送自动发行、误以为 glibc 基线有保障。建议：矩阵标注未接线/预留，glibc 基线标注人工纪律或落 CI pin。需裁定：是（基线是否强制）

### INS-94 [中] Setup 物理结构文档过期：zstd/RT_RCDATA/Authenticode vs 实际 stored+deflate overlay 尾块、默认未签名（原 E-10）
- 位置：installer/docs/02_windows_installer_design.md:150-168；installer/windows/custom_installer/architecture.md:9-18,26-34 + installer/packkit/windows/setup_image.py:5-9,76（ZIP-W stored、ZIP-P deflate、80B 尾块 overlay）、packkit/windows/cli.py:71-72（signature-mode 默认 unsigned）
- 类别：契约一致性
- 证据：architecture 仍称 payload.zst 入 RT_RCDATA、宿主壳含 UI、合并 exe 做 Authenticode 签名防 SmartScreen；实际两段式引导壳+向导、默认 unsigned。02 §5 同类。影响：按文档排查载荷/签名问题会走错路。建议：两文标注概念稿并指向 07/setup_image 现行结构。需裁定：否

### INS-95 [中] ASIO/桥 DLL 名全线过期：auraasio_bridge/auravaio_bridge/auravm_bridge 与 portable.dat 均不存在于现行载荷口径（原 E-11）
- 位置：installer/docs/02_windows_installer_design.md:98-108,137；installer/windows/portable/README.md:8-13；installer/windows/custom_installer/README.md:10；architecture.md:28,42,66 + installer/packkit/windows/toolchain.py:21（规范名 auraasio_driver.dll）、modes.py:37,124
- 类别：契约一致性
- 证据：portable README 必含清单列三桥 DLL+portable.dat+cnativeapi.dll，代码与 staging 口径无 portable.dat（全仓 grep 无实现）、ASIO 规范名已 ADR-008 改名（windows README:38 与 07:137 正确）。照清单抽验便携包会误报缺件/漏验真件（projectM 桥对未列）。建议：重写 portable 清单并补 projectM 桥对。需裁定：否

### INS-96 [中] 提权 resume 协议文档停留在旧 auto-start 口径，SHA256 失败关闭与签名校验未登记（原 E-12）
- 位置：installer/docs/06_*.md:79-87；installer/windows/README.md:73-78 + installer/windows/custom_installer/bootstrapper/bootstrapper.cpp:944-956,1037-1039,1143-1180（--elevated-resume 须提权、payload 与 resume_options 双 SHA256 钉定、缺失/不符失败关闭）、release.py:156-157（--setup-signature-check）
- 类别：契约一致性
- 证据：文档只述 --auto-start/三选一降级；现行提权续跑是失败关闭而非降级继续，操作者按旧文档预期「拒绝后仍要继续」在 resume 阶段不成立。铁律本身代码已落实，缺的是文档登记。建议：06/windows README 补 resume 协议与失败关闭口径。需裁定：否

### INS-97 [中] --build-installer 新鲜度与 staging/包内抽验、四件哈希比对等操作纪律未进分区文档（原 E-13）
- 位置：installer/windows/README.md:30-38（只给命令）；installer/docs/07_*.md:159-176（编排步骤无哈希比对）+ installer/packkit/windows/cli.py:65（--build-installer 可选，缺省复用旧向导构建）
- 类别：契约一致性
- 证据：文档未写明：改过向导必须带 --build-installer 并比对向导 app.so 哈希、pack 输入是 staging 而非 runner 输出、打包后抽验包内 app.so、四件与上轮比哈希（Setup 相同即事故）。windows README 步骤 3 带了开关但不解释省略后果。影响：r56 类旧向导复用事故无文档防线。建议：windows README §3 补纪律清单。需裁定：否

### INS-98 [低] 命名表多处与 naming.py 不符（deb 带 BUILD、flatpak 带版本、macOS 名、installer 矩阵缺件）（原 E-14）
- 位置：installer/docs/01_distribution_architecture.md:85（auradsp_{VERSION}_{BUILD}_amd64.deb）、:87（flatpak 带 -{VERSION}）；installer/README.md:72-84（缺 driver zip/驱动 deb/tar.gz，macOS 写 -macOS.dmg）vs 01:94/04:72/macos README:9（-macOS-Universal.dmg）+ installer/packkit/naming.py:91-156
- 类别：契约一致性
- 证据：01 同页 :105 又写无 BUILD 的 deb 名，自相矛盾；installer README 矩阵与「三件齐备」总则对不上（Windows 只列两件、Linux 只列两件）。建议：以 naming.py 为准逐表订正。需裁定：否

### INS-99 [低] shared/ 与 linux 子目录 README 描述不存在的资产与已退役脚本为「实现」（原 E-15）
- 位置：installer/shared/README.md:7-17（assets/license/metadata 目录均不存在，实际仅 version_resolver.py）；installer/linux/deb/README.md:3,32、appimage/README.md:23、driver/README.md:29、portable/README.md:7（称 build_*.sh 由 pack.sh 调用）+ installer/linux/pack.sh（转发 pack.py，packkit 实现；旧 .sh 为遗留未被调用）
- 类别：契约一致性
- 证据：deb README 还称输入 dist/AuraDSP-Linux-x64/，实际输入 Flutter bundle；appimage README §2 树形自相矛盾（usr/lib/auradsp 整包下又挂 lib/share 拆分）。照文档改旧 .sh 不会生效。建议：标注遗留脚本与真实实现位置，shared README 按实物重写。需裁定：否

### INS-100 [低] 02 注册表示例与代码不符：DisplayVersion 四段、URL 指向不存在的组织（原 E-16）
- 位置：installer/docs/02_windows_installer_design.md:122,131 + installer/windows/custom_installer/wizard/lib/src/engine/install_engine.dart:428-444（DisplayVersion 用发行版 0.1.0、URLInfoAbout=github.com/li589/AuraDSP）
- 类别：契约一致性
- 证据：文档示例 DisplayVersion=0.1.0.1 与 S4 裁定相反；URL 为 AuraDSP/AuraDSP。建议：同步示例。需裁定：否

### INS-101 [低] 05/02 状态口径过期：向导「未落地」、八 job、阶段计划未勾选与现状矛盾（原 E-17）
- 位置：installer/docs/05_*.md:54-56,80,103-113；02:176-183（正式安装包未落地、只能预发布）+ installer/README.md:7（已落地）、ci.yml 11 job
- 类别：契约一致性
- 证据：05/02 作为历史规划未加状态订正，读者按 02 会以为 Setup 不存在；05 §4 称 CI 八 job 与 01 十一 job 矛盾。installer README 目录树与导航漏列 06 号文档（:20-25,125-132）。建议：加「状态已更新」横幅并补 06 索引。需裁定：否

### INS-102 [低] snap/flatpak 清单文档与清单文件细节漂移（原 E-18）
- 位置：installer/linux/snap/README.md:21-32（command usr/bin/auradsp_app、extensions gnome、network/removable-media plugs）vs installer/linux/snap/snapcraft.yaml（command bin/auradsp、无 extensions、plugs 含 desktop/wayland/x11/home 无 network）；installer/docs/03_*.md:133-160 与 flatpak yml 基本一致（存疑：finish-args 未逐项全对）
- 类别：契约一致性
- 证据：snap README 照抄会与现行 yaml 不符；两者均为预留，影响限于误导维护。建议：README 以 yaml 为准或注明示意。需裁定：否

## 覆盖清单（各子分区原文）

### 子分区 A

## 覆盖清单

- 范围文件 48 个、共 3990 行，逐个通读全文（另抽查 `installer/shared/README.md`）：
  - `installer/release.py`（385 行）
  - `installer/shared/*.py`（version_resolver.py 85 行；shared/README.md 抽查一致性，见 A-22）
  - `installer/packkit/` 顶层 *.py 共 13 个（__init__/archives/common/defaults/deliver/hashing/manifest/naming/paths/release_api/resources/staging/version，合计 1150 行）
  - `installer/packkit/linux/*.py` 共 12 个（__init__/appimage/build/bundle/cli/deb/driver_deb/modes/perms/portable/release_plan/textio，合计约 1438 行）
  - `installer/linux/` 全部手写源 21 个：pack.py、pack.sh、appimage/{AppRun,build_appimage.sh,tools.pins}、deb/build_deb.sh、driver/build_driver_deb.sh、portable/build_portable.sh、shared/auradsp.desktop、flatpak/org.auradsp.AuraDSP.yml、snap/{snapcraft.yaml,snap-local/auradsp,snap-local/auradsp.desktop} 及 8 个 README（README 按任务口径抽查与代码一致性，实际亦通读）
- 跳过：各目录 `__pycache__/*.pyc`（生成物）；`installer/packkit/android/`、`installer/packkit/windows/` 子目录（非本分区，仅为核对 A-01 接缝与旧脚本引用面做过定向 grep/片段读取）；installer/docs、installer/tests（非本分区，仅 grep 核对调用关系）。
- 近期改动重点核对：`git diff 843c9c5b..HEAD -- installer/` 本分区仅 release.py、release_api.py 两文件，已逐行看 diff 并实测 A-01 的 TypeError。
- 计数：高 2 / 中 13 / 低 8，共 23 条。

### 子分区 B

## 覆盖清单

| 文件 | 行数 | 方式 |
|---|---:|---|
| installer/packkit/windows/__init__.py | 7 | 全文 |
| installer/packkit/windows/cli.py | 213 | 全文 + diff |
| installer/packkit/windows/driver.py | 152 | 全文 |
| installer/packkit/windows/driver_payload.py | 189 | 全文 |
| installer/packkit/windows/installer_build.py | 126 | 全文 + diff |
| installer/packkit/windows/modes.py | 170 | 全文 |
| installer/packkit/windows/payload.py | 42 | 全文 |
| installer/packkit/windows/projectm.py | 112 | 全文 |
| installer/packkit/windows/release_plan.py | 214 | 全文 + diff |
| installer/packkit/windows/setup_image.py | 187 | 全文 + diff |
| installer/packkit/windows/signing.py | 299 | 全文 + diff |
| installer/packkit/windows/toolchain.py | 117 | 全文 |
| installer/windows/pack.py | 58 | 全文 |
| installer/windows/custom_installer/driver/install_vaio.ps1 | 290 | 全文（BOM/CRLF/无 && 已字节核验） |
| installer/windows/custom_installer/driver/README.txt | 111 | 全文抽查一致性（任务所述 driver/README.txt 在仓内即此路径） |

合计 15 文件 / 2287 行，无跳过。分区外仅只读核对接缝：bootstrapper CMakeLists/VerifyTrustedPublisher、installer/release.py 参数转发、packkit/paths.py 与 staging.py 的路径/拷贝语义、installer/tests/test_packkit_unit.py 既有签名模式单测覆盖面。未运行 Windows 侧构建/签名实测，涉及 signtool/devcon/bcdedit 本地化行为的条目已按代码证据与存疑标注。

### 子分区 C

## 覆盖清单

通读文件 34 个、8062 行（wc -l 口径）：

- bootstrapper/ 5 文件 1347 行：bootstrapper.cpp(1217)、trusted_publisher.h(7)、CMakeLists.txt(63)、bootstrapper.rc(34)、bootstrapper.manifest(26)。
- wizard Dart 12 文件 5455 行：lib/main.dart(54)、lib/src/app.dart(1645)、args.dart(196)、aurora_background.dart(354)、theme.dart(41)、engine/cleanup_policy.dart(34)、driver_notice.dart(34)、install_engine.dart(1562)、models.dart(281)、payload.dart(432)、update_policy.dart(217)、win32.dart(605)。
- wizard/windows/runner 手写源 11 文件 864 行：main.cpp(91)、flutter_window.cpp/h(71/33)、win32_window.cpp/h(288/102)、utils.cpp/h(69/19)、resource.h(16)、CMakeLists.txt(40)、Runner.rc(121)、runner.exe.manifest(14)。
- wizard 配置 3 文件 69 行：pubspec.yaml(31)、analysis_options.yaml(33)、l10n.yaml(5)。
- lib/l10n/*.arb 3 文件 327 行：app_en/ja/zh.arb 各 109 行；脚本核对三语各 78 键、键集差为空、占位符集合逐键一致。

跳过（注明理由）：windows/flutter/generated_plugin_registrant.cc/h、generated_plugins.cmake（generated_*，按任务跳过）；lib/l10n/gen/*.dart 4 文件与 lib/l10n/app_localizations.dart 转发垫片（gen-l10n 产物/转发，非手写逻辑）；wizard/windows/CMakeLists.txt 与 windows/flutter/CMakeLists.txt（不在 runner/* 分区内，未通读，BINARY_NAME 等定义未核）；resources/app_icon.ico（二进制）；wizard/test/*.dart（仅看本轮 diff 新增用例，未通读）；driver/install_vaio.ps1 与 packkit（其它分区，仅在 C-05/C-06 引用其调用契约）；.dart_tool/build/.idea 等构建产物。

### 子分区 D

## 覆盖清单

分区文件 22 个、7524 行，全部通读，无跳过：

| 组 | 文件 | 行数 |
|---|---|---|
| packkit/android | __init__/artifacts/build/cli/deploy/release_plan/signing/unlock（8） | 2224 |
| android 薄壳 | deploy.py/pack.py/pack.sh（3） | 82 |
| installer/tests | android_deploy/android_pack/packkit_linux/packkit/release_atomic/release_clean_work/setup_elevation（7） | 2739 |
| windows/tests | test_pack_fixture（1） | 334 |
| wizard/test | app_flow/perf_widgets/wizard_logic（3） | 2145 |

实跑验证（本机 Linux，只读、临时目录）：android_pack、android_deploy、packkit、packkit_linux、
release_atomic、release_clean_work 六套 rc=0 全过；setup_elevation 按设计 SKIP rc=0（见 D-04）；
pack_fixture 因无 flutter 在 PATH 失败并级联 traceback（见 D-14）。
Dart 测试未在本机跑（无 flutter 工具链），仅静态审查。
交叉引用分区外：test/smoke/smoke_android_installer_contract.py（unlock 纯逻辑）、
smoke_android_deploy_hygiene.py（wait_boot 注入式用例）——存在但不计入本分区覆盖；
deploy 单测未接 CI 的结论已核全部 workflow 与 test/runner.py。

铁律对照小结：resume SHA256 钉定——native 摘要不符/缺失两用例真能抓回归，但整套可 SKIP 假绿（D-04）、
坏 ACL/错发布者无证据（D-06）；四件哈希——清单内容无独立复算证据（D-15）；
projectM 缺桥拒包——Android 必需库清单未字面量钉死（D-03），Windows fixture 夹具 staging 无桥也照常打包
（桥门在 release_plan._verify_projectm_bridge，分区外，未审其测试）；
Android 签名/部署安全——密钥不打印不落盘实现合规，验签判读可假阳性（D-02），解锁回退面未测（D-12）。

### 子分区 E

## 已核对无误（抽样）
- projectM 缺桥拒包：07 §8.5/02 附记/03 附记/04 §1.4 与 release_plan.py:124-135、linux bundle.py:35-38、android artifacts.py:29 一致；AURADSP_PROJECTM_SDK 全仓仅文档提及废除。
- .cat 签名者门主体：07 §4 与 signing.py:82-166 一致（除 E-05 口径宽窄）。
- AppImage 原子 rename：appimage.py:180-191 os.replace；deliver 归集 staging+rename：deliver.py:55-70，07 未述但不矛盾。
- release.py --publish 明确失败、light 先 full 后、Linux/Android 单档、Android --sign 拒绝、缺密钥 debug 只告警：文档与代码一致。
- linux pack.sh 转发壳、windows/android pack.py 薄壳、--verify/--what-if/--plan/--dry-run 参数存在性：一致；pack.py 无 --out-dir（--out），文档未误写。
- windows README §7「按镜像名强杀」与 §8 路径核对并存：代码 win32.dart:472-565 按路径核对，install_engine.dart:1433 注释仍写镜像名——文档 §7 误导、§8 正确（并入 E-12 类维护订正，未单列）。

## 覆盖清单
- 文件：23 个（docs 01-07 共 7、installer/README、windows/README、custom_installer README+architecture、android/macos/shared/windows-portable/linux-portable README.portable、linux 下 7 个 README），共 2284 行，全部通读。
- 抽查断言：约 72 条（命令/参数 18、路径/产物名 20、流程/门禁 14、版本 6、签名/提权 14），逐项 grep/read 代码核对；代码侧只读断言相关文件，未通读 packkit 全量。
- 跳过：05/06 的历史验证记录数字（flutter test 项数等）未复跑；flatpak finish-args 逐项、deb control 全字段、向导 UI 文案未全对；macOS 为预留规格仅核命名与不存在 pack.sh。
