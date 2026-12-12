# INS-01～INS-23 对抗式复查

- 范围：`~/workspace/review-2026-12-12/INS.md` 的 INS-01～INS-23；仓库 `~/workspace/AuraDSP`，分支 `feature/linux`，HEAD `1df27390`（审查登记提交，其父为登记基线 `f40a7451`）。只读复查，未改仓库；INS-01/16/19 另以 `python3 -B` 在内存中复现。
- 方法：逐条假设误报，打开引用位置与上下文，查调用方、守卫与现有测试是否中和；高/中均实际打开源码，低核位置陈述。
- 统一重定级：高=运行时崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件运行时错误、提权/安全面收紧、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。
- 计数：**确认 23 / 存疑 0 / 误报 0**；新定级 **高 1 / 中 14 / 低 8**。原高中的 INS-02、INS-05 经对抗复查降为中（理由见表内），其余高/中维持原级，INS-19 由中降为低。个别条目的局部陈述有出入（INS-16 的 Linux 路径、INS-17 的 portable 注释、INS-19 的正则注释意图）已在理由中注明，不构成整条误报。

|ID|结论|新定级|需裁定|工作量S/M/L|测试接缝（现有可钉/需新建/无）|一句理由（含关键源码证据/反证）|
|---|---|---|---|---|---|---|
|INS-01|确认|高|否|S|现有可钉|`release.py:344-347` 无条件转发 `signature_mode/setup_signature_check`，而 `linux/release_plan.py:151-153` 的 `run_pack` 无此二参，内存复现抛 `TypeError: unexpected keyword argument 'signature_mode'`，Linux 编排真打包与 `--dry-run` 必崩且无守卫中和。|
|INS-02|确认|中|是|S|需新建|四支 `build_*.sh` 仍可执行、子目录 README 仍称其为实现且由 `pack.sh` 调用，但脚本只查旧四件不查 projectM 桥/核心（`build_appimage.sh:21-24`）、AppImage 就地直写目标（`:72`）；正式 packkit 路径不受影响、需误入旧入口才产出缺门禁的同名包，故由高降中，删 vs 保留参考形态需裁定。|
|INS-03|确认|中|是|S|现有可钉|`driver_deb.py` 的 `MODPROBE_CONF` 只有 `enable=1`、自检脚本无卡号 WARN，而旧 shell（`build_driver_deb.sh:32,48-55`）、driver README 与三语 l10n 均为 `index=2 enable=1`，且驱动包 Version 无 Debian 修订号（主包 `deb.py` 为 `{version}-1`），同版本修复无法经 apt 升级投递；`hw:Loopback` 按名可用故非高，版本策略需裁定。|
|INS-04|确认|中|否|M|现有可钉|`release.py` 的 `work_dir`/档位 `out_dir` 均 `exist_ok=True` 复用，`expected_artifacts` 只按名推路径、`deliver.materialize` 只查 `is_file()`，无 mtime/本次产出断言，全仓亦无与上一轮 SHA256SUMS 的比对执行点，旧包可冒充本轮且清单自洽。|
|INS-05|确认|中|是|M|现有可钉|`release.py` 门禁只有版本/git 头（dirty 仅 WARN）/平台，不查分支=main、tag 对应与 CI，`_git()` 不看 returncode 使 rev-parse 失败也呈 head=unknown、dirty=False 的 OK；但 deliver 轮次含测试交付、`--publish` 未接线靠手工投放，是否设硬门或加发行档位需裁定，故由高降中。|
|INS-06|确认|中|否|M|现有可钉|`release.py` 先 `preflight()` 后 `prepare(build)`，Linux preflight 把 bundle 缺件列 FAIL，干净树 `--build` 被自己要构建的 bundle 挡下；`--dry-run` 转调 pack `--what-if` 后 `staged_bundle` 先 `check_bundle` 同样 die，`cli.py` 的 `--build --what-if` 还显式跳过构建，直调 `pack.sh --build` 是唯一绕行。|
|INS-07|确认|中|否|S|现有可钉|`normalize_tiers`（`linux/release_plan.py:129-136`）只查数量不查取值，preflight 对未知档位/addons/none 一律 `required=()` 显示「core：bundle 自带」OK，而 addons 实际需资源包、bogus 要到 pack.py 的 argparse choices 才以子进程 traceback 拒绝，预检结论说谎。|
|INS-08|确认|中|否|S|现有可钉|preflight 平台门只查 `sys.platform=="linux"`，`platform.machine()` 仅拼文案，`check_bundle` 只查存在与执行位不读 ELF e_machine，而产物名/deb control 写死 `amd64`/`x86_64`，异架构机拿现成 bundle 打包可全程绿灯产出架构标注不符的包。|
|INS-09|确认|中|否|S|现有可钉|`check_bundle` 用跟随链接的 `is_file()` 判必需件，staged/deb/appimage 均 `copytree(symlinks=True)`、portable 顶层 `copy2(follow_symlinks=False)`，perms 对链接一律跳过，无一处校验链接目标落在 bundle 内，绝对/逃逸链接原样进包到用户机断链并泄漏构建机路径。|
|INS-10|确认|中|否|M|需新建|Linux `_build_projectm`（`linux/build.py:91-118`）见 SDK `.so` 存在即复用、只查头文件，Windows `projectm.py:57-99` 见 `.lib` 即复用且 `stage` 先拷桥后拷核心、缺 DLL 时半更新 staging，两侧均无 vendor 来源/新鲜度印章，vendor 升级后旧 libprojectM 静默进包。|
|INS-11|确认|中|是|M|现有可钉|`resources.py` 中 `SHA256SUMS.txt` 缺失时 `expected_sums` 为空、逐包对账整段跳过，`addons` 对 core/full 缺失静默跳过只剩 addon 也合并，`_extract_pack` 的 user_data 隔离只认正斜杠 `user_data/` 前缀而 `user_data\evil`/`./user_data/` 在 Windows 落入同一目录不被拦截；资源包自产、威胁有限故中，清单缺失降级口径需裁定。|
|INS-12|确认|中|否|M|需新建|`defaults.py:44-72` 把目标路径写进源码树固定标记文件 `.auradsp_emit_defaults` 且 finally 删除，并发打包互相覆盖/误删、强杀残留，成功判据仅 `defaults/manifest.json` 存在使陈旧 manifest 可冒充本轮生成，flutter test 亦无超时。|
|INS-13|确认|中|否|S|现有可钉|`appimage.preflight` 对缓存哈希不符报「会重新下载」的 WARN，但 `fetch_pinned` 只在文件缺失时下载、哈希不符删缓存后 die，本轮必失败重跑才自愈；`_download` 临时名固定 `.part` 使并发下载互相截断，`read_pins` 重名后行覆盖、sha 只查长度、url 不要求 https（靠哈希兜底）。|
|INS-14|确认|中|否|M|现有可钉|`linux/release_plan.py:190-216` 的 `post_check` 对 deb 只看 `dpkg-deb --info/--contents` 的 rc 且丢弃输出、tar 只查顶层目录名、AppImage 只查执行位+ELF magic，不核 Version/projectM 件/modprobe 内容，未知后缀静默跳过，`ver` 为空时直接 KeyError，错包/旧包可穿过自检。|
|INS-15|确认|中|否|S|需新建|AppImage 已改临时文件+`os.replace`，但 deb/driver_deb/portable 仍把 dpkg-deb/tar 输出直写 `out_dir` 最终名（`deb.py`、`driver_deb.py`、`portable.py` 的 build 尾段），中途失败即在最终路径留截断文件并毁掉上一份好包，直调 pack 时危害实在。|
|INS-16|确认|低|否|S|现有可钉|`apply_resources(kind="none")` 不看 what_if 直接 rmtree（现调用方传副本故未酿祸，Linux `staged_bundle` 的 what-if 亦不复制，危害在 Windows `prepare_staging_copy` 的整树复制+写 build-info 与函数契约本身），`parse_only(",")==()` 经内存复现且 cli 打印未选中后 rc=0 假绿。|
|INS-17|确认|低|是|M|现有可钉|`archives.py` 头注释称排序使 zip 逐字节可复现，但 `zf.write` 写入 mtime/权限位、空目录被 rglob 丢弃、符号链接被解引用；portable 注释其实已明示「不可复现性口径」属局部反证，然 tar 的 gzip 时间戳/uid/gid/uname/mtime 与 deb changelog 当前时间仍使「内容同而哈希异」恒真，是否立项可复现构建需裁定。|
|INS-18|确认|低|否|S|现有可钉|`deliver.materialize` 不校验 `item.name`（含 `../`/绝对路径可写出 staging、重名后者覆盖前者且 `write_sums` 按名建 dict 静默合并），`commit_staging_dir` 的 lexists→replace 有 TOCTOU 窗口，`make_dir` 的 exist_ok 与拒绝覆盖口径相悖仅测试在用；调用方均传内部常量名故低。|
|INS-19|确认|低|是|S|现有可钉|`version_resolver.py` 的 `--get/--check-tag` 缺值 `argv[index+1]` 抛 IndexError、未知参数被忽略照常打印 export 行，`VERSION_RE` 放行前导零与两位数修订号（注释明示只做下限校验、属局部反证），`--version` 可覆盖真相源仅格式校验，`release.py` 重复调用使 try 的 FAIL 分支不可达；版本真相源未被绕过故由中降低，修订号规则 vs 放宽需裁定。|
|INS-20|确认|低|否|S|需新建|`manifest.refresh_dist_manifest` 工具缺失静默 return、rc 非零只 warn 且 post_check 不验，`refresh_build_info` 每次追加「# pack.py 附加记录」段不去重且 `write_text` 未钉 `newline="\n"`，Windows 上写 CRLF 与 hashing 的 LF 纪律不一致，清单可过期/叠段而打包照常成功。|
|INS-21|确认|低|否|S|现有可钉|deb 图标逐尺寸缺失即 continue、SVG 缺失也静默（AppImage 缺 256 图标却 die），`perms.normalize_tree` 把非 ELF 文件全压 644 剥掉 bundle 内脚本执行位靠调用方逐个恢复，deb/snap 描述仍写已取消的 system 模式、copyright 写 All rights reserved 与 GPL-3.0 相悖、portable README 的 modprobe 无 index=2。|
|INS-22|确认|低|否|S|需新建|flatpak 清单装 `org.auradsp.AuraDSP.desktop/.png` 而 desktop 内 `Icon=auradsp` 不改名引用、依赖仓内不存在的 `bundle/` 与 `desktop/` 且无 projectM 校验，snap organize 丢 defaults/build-info、version 写死 0.1.0 且注释称 CI 注入但无接线、snap README 与 yaml 的 command/plugs 不符，`shared/README` 描述不存在的 assets/license/metadata 子目录；均为预留面故低。|
|INS-23|确认|低|否|S|现有可钉|全仓 grep 证 `modes.resolve_tiers` 仅测试调用而生产走 `release_plan.normalize_tiers` 的另一份实现，`bundle.default_packs_dir`/`version.pubspec_version`/`deliver.make_dir` 无生产调用，`naming.py:45` 注释还指向 resolve_tiers 为门禁来源与实际执行点不符，是改错地方的维护陷阱。|
