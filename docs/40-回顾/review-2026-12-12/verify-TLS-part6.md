# TLS-143..171 对抗式复查（阶段二）

口径：先假设误报找反证；新定级按用户影响（开发工具缺陷除非坏产物/坏代码能溜过门禁或损坏仓库，否则不评高）。登记路径有两处笔误：实际文件为 `tools/resource_pipeline/clean_and_organize.py`（非 clean_and_organize_resources.py）、`sync_milkdrop_assets.py`（非 sync_milkdrop_presets.py），行号与内容对应无误。登记后无新提交修复本片问题（HEAD 即登记提交 1df27390）。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| TLS-143 | 确认 | 低 | 否 | S | 需新建 | 参数无校验/静音序列误导属实，但 rms 行本身可分辨、失败不 free 仅进程退出回收 |
| TLS-144 | 确认 | 低 | 否 | S | 需新建 | 7 件顶层 WinDLL 无守卫、部分返回值不查属实，探针工具小瑕疵 |
| TLS-145 | 确认 | 中 | 否 | S | 需新建 | /tmp 实测目录+--brand/--model 两文件同写一处、计数成功 2、报告只剩 1 条 |
| TLS-146 | 确认 | 低 | 否 | S | 需新建 | ../../ 穿越被斜杠替换中和（见证据），仅品牌恰为 `..` 逃一层+空型号 `.vdc`+保留名未拦 |
| TLS-147 | 确认 | 低 | 否 | S | 需新建 | 参数无校验属实，但 sections 0 在拟合期崩、未写空 VDC（见证据），且 rc=1 |
| TLS-148 | 确认 | 中 | 否 | S | 需新建 | parse_vdc 放行不等长/nan/inf/空段而引擎 DDCParser 全拒，WARN 仍计成功 |
| TLS-149 | 存疑 | 低 | 是 | S | 需新建 | 48k 系数逐采样率重算非复用，偏差量级未证显著（见证据实测） |
| TLS-150 | 确认 | 低 | 否 | S | 需新建 | 报告非原子覆写、旧 CSV 缺 file 列在转换后 KeyError、公式注入面均属实 |
| TLS-151 | 确认 | 低 | 否 | S | 需新建 | 源路径写死、缺失 return 后退出 0、未知参数被吞；无调用方故不升中 |
| TLS-152 | 确认 | 高 | 是 | M | 需新建 | --execute 无计数下限/原子性，空源可把 manifest 清空且 .irs/.vdc 被 gitignore 不可 git 恢复，坏包可续产 |
| TLS-153 | 确认 | 高 | 否 | M | 现有可钉 | manifest 实测 2584 条/46 组重复/86 冗余，28 组同路径不同 hash，内容静默丢失已在现行清单 |
| TLS-154 | 确认 | 中 | 否 | S | 需新建 | FLAC 恒判损坏、无 fmt 的 RIFF 编造元数据放行、奇数 chunk 填充未处理均实测 |
| TLS-155 | 确认 | 中 | 否 | M | 需新建 | .vdc 只查 >32B；car 命中 Cardioid、lg 命中 algorithm 实测 |
| TLS-156 | 确认 | 低 | 是 | S | 需新建 | core 选取 tie 序/DDC 先到 10 依赖 walk 序、build_date 写死；单机个人管线影响有限 |
| TLS-157 | 确认 | 低 | 否 | S | 需新建 | 单文件异常拖垮扫描、walk 错误被吞、symlink 口径不一致属实 |
| TLS-158 | 确认 | 中 | 否 | S | 现有可钉 | /tmp 实测 ../secret.txt 被打进 zip；manifest 为可信输入故不升高 |
| TLS-159 | 确认 | 中 | 否 | M | 现有可钉 | 磁盘实扫文件集与 manifest items 脱节、total_files≠items、.EEL 漏包、超深 milkdrop 照打包 |
| TLS-160 | 确认 | 高 | 否 | M | 现有可钉 | 非原子出包+SHA256SUMS glob 重登记陈旧 zip，陈旧 addon 还会被 packkit glob 合并且哈希背书 |
| TLS-161 | 确认 | 中 | 否 | S | 现有可钉 | manifest hash_md5/size 打包时零核对（插件 synthetic 条目反而实算） |
| TLS-162 | 确认 | 中 | 否 | S | 现有可钉 | 空 addon 出空 zip、枚举拼写静默落 full/漏 addon；异平台 .clap 双带是 LSP-3 裁定形态（见证据） |
| TLS-163 | 确认 | 中 | 否 | S | 现有可钉 | 演练只查路径存在、user_data 断言恒真、addon 不演练、assert 可被 -O 关闭 |
| TLS-164 | 确认 | 低 | 否 | S | 现有可钉 | set 序+mtime 入包不可复现、calculate_md5_bytes 死代码、docstring 体积过期 |
| TLS-165 | 确认 | 中 | 是 | M | 现有可钉 | 双包先后 replace 中途失败新旧混搭，kResourceBundleVersion +1 只靠打印 |
| TLS-166 | 确认 | 中 | 否 | S | 现有可钉 | 结构校验仅 plugins 一项，缺类别/dropped=0/无 .vdc 照常成功（下游 smoke 未接 CI） |
| TLS-167 | 确认 | 低 | 否 | S | 现有可钉 | tmp 同名残留可进 APK、全量入内存属实；可复现子陈述不成立（见证据） |
| TLS-168 | 确认 | 中 | 否 | M | 需新建 | 非原子镜像、DST symlink 写穿、unlink 竞态属实；空源全删已被守卫中和（见证据） |
| TLS-169 | 确认 | 中 | 否 | S | 需新建 | --check 不查非脚本残留/超深/大小写碰撞/symlink 漏收，镜像漂移假绿 |
| TLS-170 | 确认 | 中 | 是 | S | 现有可钉 | 仓内已无调用方、staging 无守卫、合并记录被丢弃、docstring 过期 |
| TLS-171 | 确认 | 中 | 否 | M | 需新建 | cal2vdc/clean/sync/merge 四件确无自动化覆盖（build_packages 有 3 smoke、android 有产物 smoke） |

## 误报/存疑/降级关键证据

- **TLS-143（部分夸大）**：`mc_monitor_rec.py:87-91` 每秒行打印 rms 数组，全静音为一串 0、与 FL 真信号（rms[0]>0）可区分，误导主要在末行 walk sequence 全 0；`seconds<=0` 空序列返回 0（:69,91-93）、argv 缺失/非整数裸崩（:43-44）、read 失败 return 1 不 free（:76-78，进程随即退出）、RMS 3 位小数（:87）属实。
- **TLS-144**：`mem_*.py` 7 件均顶层 `ctypes.WinDLL`（如 mem_quick.py:8-9），Linux 上 AttributeError；但多处 VirtualQuery 已查 `if not r`（如 mem_regions.py:68），「打印全零冒充」主要在 GetGuiResources 等（mem_gui_resources.py:27-30）；mem_quick.py:6 `import os` 死导入（全文 os. 0 处）。
- **TLS-146（主陈述被反证，降级低）**：品牌/型号经 `re.sub(r'[\\/:*?"<>|\t\r\n]'," ",…)`（cal2vdc.py:402-403，guess_names :376 同），/tmp 实测 `--brand ../../evil` 落到 `ddc/.. .. evil/X.vdc` 未穿越；残余：品牌恰为 `..` 时 safe_b=`..`，dst_dir=outdir/ddc/.. 逃一层；`--model ' '` 实测生成 `ddc/B/.vdc`；CON/尾随点/超长名在 Windows 仅 open 失败计 FAIL，不写出界。
- **TLS-147（半成品陈述被反证，降级低）**：/tmp 实测 `--sections 0` 在 fit_peaks 的 least_squares（cal2vdc.py:264）抛 zero-size、convert_one 尚未写盘，输出目录无文件，main 计 FAIL 返回 1；负 sections 在 geomspace（:253）崩。残余仅参数无前置校验、报错晦涩、--smooth 负值静默当 0（:390）、超大 sections/max-gain 无上限。
- **TLS-148（5 倍数子陈述不实）**：parse_vdc 已查 %5（cal2vdc.py:300-301）；但 /tmp 实测不等长（44k 1 节/48k 2 节）、nan/inf、空段均被 parse_vdc 放行，而引擎 `engine/legacy/jdsp/Effects/vdc.c:111-152` DDCParser 对两节不等长/非 5 倍数/空/非有限（get_doubleVDC isfinite）整份拒绝。WARN 仍成功：convert_one :414-424 只拼 check 字符串照常返回 row，main 计 ok。
- **TLS-149（存疑）**：build_vdc_text（cal2vdc.py:269-280）对 TARGET_RATES 逐采样率以同一 (gain,fc,q) 重算 peaking 系数，48k 并非复用 44.1k 系数；拟合/回读校验只在 44.1k（:398-399,411-413）属实。/tmp 合成曲线实测两采样率响应差 ≤10kHz 最大 0.11dB、16kHz 0.40dB、20kHz 0.81dB（双线性翘曲固有量级）；assets 内无 .vdc 可测真实库偏差。缺：真实校准曲线在 48k 的偏差量级与可接受阈值裁定，故存疑不确认中。
- **TLS-151（降级低）**：SOURCE_IMPULSE_DIR 写死（clean_and_organize.py:29）、缺失 print 后 return（:240-242）、`__main__` 只认 --execute 其余参数全吞且退出 0（:507-509）属实；全仓 grep 无自动化调用方，假绿不传导门禁。
- **TLS-152**：--execute 落盘段 clean_and_organize.py:398-498 无计数下限（liveprog_found=0 仅打印 :462）、copy2 原地覆盖、manifest 直接覆写（:492-494）、无陈旧清理、手工条目重跑全抹（.ai/memory/2026-10-12.md:455 亦载 manifest 手工追加刻意不重跑）；.gitignore:83-84 忽略 /assets/**/*.irs|vdc，覆盖后 git 不可恢复二进制资产。源缺失有守卫（:240）但源存在而空/残缺无守卫。
- **TLS-153**：本机实测 assets/manifest.json 2584 条，relative_path 与 id 均唯一 2498、46 组重复、86 条冗余；其中 28 组同路径 hash_md5 不同（如 DTS Headphone-X - 7.1ch.irs 两条 size 7244/193148），18 组同 hash。成因：id/relative_path 只由 clean_name 派生（clean_and_organize.py:335-336,379-381），liveprog 按文件名派生（:450-451）同名不同目录内容撞车；落盘后写覆盖（:420-435）。
- **TLS-154**：/tmp 实测 fLaC 头文件 inspect_wav_header 返回 None（恒判损坏，clean_and_organize.py:101-143 只认 RIFF/WAVE）；无 fmt chunk 的 RIFF 返回 valid 且 channels/rate/bits 为编造默认 2/44100/16；fmt 前奇数字节 chunk 未跳 pad 字节致 fmt 找不到仍 valid。
- **TLS-155**：.vdc 入选仅 size>32（clean_and_organize.py:280-286）；/tmp 实测 classify_ir('Cardioid Mic')=03_acoustic_spaces（car 子串，:64）、extract_brand_for_ddc 对 algorithm 路径返回 LG（:216-225 裸子串）。
- **TLS-156（降级低）**：IR core 按 score 排序 tie 时保持 ir_groups 插入序即 os.walk 序（:340-352），DDC core 为品牌内先到 10 个（:377，brand_counts 随 ddc_groups 遍历序）；build_date 写死 2026-10-11（:473）且 manifest 无资源版本号，与 resources-v{version} 版本线脱钩属实。
- **TLS-158**：/tmp 实测 build_zip({'../secret.txt'}, assets) 把 assets 外文件以 arcname `../secret.txt` 打入 zip（build_packages.py:72-105 无 resolve 校验；绝对路径时 root/rel 直接指向绝对处）；重复 arcname 被 set 中和、大小写互覆在 Windows 解压侧发生。manifest 为本机可信输入，故中不升。
- **TLS-159**：core/full 文件集含 liveprog/milkdrop/plugins 磁盘实扫（build_packages.py:196-214）而包内 items 仅 manifest 条目+plugin_items（:228,239），total_files=len(路径集) 与 items 数必不一致（叠加 TLS-153 重复条目）；liveprog 扫描 `f.endswith(".eel")` 大小写敏感（:199）漏 .EEL，milkdrop 任意深度照收（:208-214）与选择器 ≤2 级口径脱节。
- **TLS-160（缺文件子陈述已被 LSP-4 中和）**：build_zip 写前全量预检缺失抛 PackagingError（build_packages.py:72-82），「写循环缺文件静默跳过」不成立；但先 unlink 旧包再原地写（:83-95）非原子、SHA256SUMS 以 `DIST_DIR.glob("auradsp-*.zip")` 收集（:359-366）陈旧 zip 被新鲜哈希重登记属实，且 packkit addons 档 glob auradsp-addon-*.zip 合并（installer/packkit/resources.py resource_pack_paths）使陈旧 addon 能带背书哈希进交付。
- **TLS-162（异平台子陈述为裁定形态）**：core/full 双带 win+linux .clap 是 LSP-3 owner 裁定（build_packages.py:241-248 注释、独立分平台包另出），合并侧 packkit 按平台过滤异平台份（resources.py _is_foreign_platform_clap），不算缺陷；空 addon 出空 zip（/tmp 实测 build_zip(set()) 产 0 条目 zip，:269-272 三 addon 无下限）、tier/type/category 拼写错误静默（:185-195，full 无条件收全部）属实。
- **TLS-165/166**：build_android_assets.py:134-161 先 derive core replace、再 normalize ddc，中途失败混搭；版本戳仅 print 提醒（:157-158），kResourceBundleVersion 在 resource_unpacker.dart:27。结构校验仅 plugins 非空（:89-93），dropped=0/缺类别/无 .vdc 不拦；下游 smoke_android_resource_pack 查必备类别但 grep .github/workflows 无接线。manifest 剔除按 relative_path 精确匹配（:76-78），反斜杠写法条目残留、重复条目原样保留。
- **TLS-167（可复现子陈述不成立）**：固定时间戳+external_attr（build_android_assets.py:43,98-104），同一输入字节确定，docstring 承诺成立；仅条目序随源包。tmp 为 dst.with_suffix(".tmp") 同名（:96,117），崩溃残留在 android assets 目录会被 AGP 打进 APK；kept/entries 全量 bytes 入内存（:58,111）属实。
- **TLS-168（空源子陈述被中和）**：sync_milkdrop_assets.py:51-53 源为空/不存在直接 return 1，不会全删目标；非原子逐文件 copy2 后删 removed（:77-88）、collect 后外部删除使 unlink 崩（:84）、DST 文件 symlink 时 copy2 写穿目标、目录 symlink rglob 漏收（:30-40）属实。唯一接线 build_windows.ps1:457。
- **TLS-169**：collect 只收 .milk/.milkdrop（sync_milkdrop_assets.py:30-40），DST 非脚本残留不进 dst 集故 --check 不报；超深目录两侧同收同绿；大小写碰撞 dict 键大小写敏感无 casefold 检测；源目录 symlink 漏收时 src/dst 同缺亦绿。
- **TLS-170**：merge_resources.py 全仓 grep 无调用方（installer/linux/pack.sh 已改 packkit 进程内 apply_resources，installer/packkit/linux/bundle.py:76）；--staging 无守卫，apply_resources 对 full/light rmtree resources 下五子目录、none rmtree 整个 resources（installer/packkit/resources.py _clear_tier_content/apply_resources）；不传 platform 异平台 .clap 全保留；返回值 records 被丢弃（merge_resources.py:44）；docstring 称 pack.sh 经本脚本已过期。
- **TLS-171**：grep 实证 build_packages 有 smoke_lsp4/lsp125/lsp68 三件、build_android 有 smoke_android_resource_pack（查产物非脚本逻辑）；cal2vdc/clean_and_organize/sync_milkdrop_assets/merge_resources 无任何测试引用。
