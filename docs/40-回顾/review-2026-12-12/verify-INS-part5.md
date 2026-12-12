# INS-89～INS-102 对抗式复查（文档类）

- 仓库：`~/workspace/AuraDSP`，分支 `feature/linux`，HEAD `1df27390`（审查登记提交；其父 `f40a7451` 为 INS 登记基线，`installer/` 无差异）。只读复查，未改仓库。
- 方法：假设误报，逐条打开文档引用与代码真相，查已订正/上下文限定（历史稿、预留、概念层、「后续」等）是否足以反证。
- 统一重定级：高=运行时崩/数据错/安全可利用/发行物损坏或必崩；中=特定条件运行时错误、安全面、门禁假绿、明显维护陷阱；低=卫生/文案/文档漂移。纯文档误导通常低，除非直接导致危险操作/发行错误才中。
- 需裁定：产品语义/架构/行为/威胁模型=是，纯订正=否。
- 结果：确认 14 / 存疑 0 / 误报 0；新定级 高 0 / 中 4 / 低 10。

|ID|结论|新定级|需裁定|工作量S/M/L|测试接缝（现有可钉/需新建/无）|一句理由（含证据）|
|---|---|---|---|---|---|---|
|INS-89|确认|低|否|S|现有可钉|02:89-91 与 custom README:14 称 Per-User 免 UAC 且未写条件，但 `models.dart:8-9` asio/vaio 默认 true、`install_engine.dart:26-27` 任一勾选即提权，默认安装必弹 UAC；且 windows README:76 §6 只写 allUsers/VAIO、漏 ASIO，同错——纯预期误导、无危险后果，故由高降低（wizard_logic_test 已钉 installNeedsElevation）。|
|INS-90|确认|中|否|S|需新建|`--allow-unsigned-driver` 在 cli.py:53-55/modes.py:53/payload.py:41-42 可把 driver/portable/setup 签名门降级为警告，07:127-128 却只登记 staging 降级、07:133-134 称 .cat 必须 Valid，而 signing.py:119-136 实际允许非 Valid+随包 .cer 背书且不设 signer_thumb；help 自注「发行严禁」只部分缓解，门禁口径假绿属安全面，故中。|
|INS-91|确认|低|否|S|现有可钉|01:71 源产物 `AuaraDSP_Engine_v{版本}.zip`（artifacts.py:196、build_module.py:134）与 01:93/109、04:20、android README:40 交付名 `AuraDSP-KSU-…` 并存且未解释改名点，deploy.py:170 只 glob 后者、手工源产物不带 --zip 找不到；Auara 拼写已由 docs/10 版本双线规范:20 与 build_module 头注释定型，补关系说明是纯订正、无需裁定。|
|INS-92|确认|低|否|S|现有可钉|04:11/16-20 与 installer README:70/80-83 写 `dist/` 根，04:50、android README:30 与 cli.py:33-34 默认 `dist/android/`、release 归集 deliver-rNN，三口径并存照前者找包扑空；仅落点误导，故低。|
|INS-93|确认|中|是|M|需新建|01:162「后续」限定只缓解矩阵时态：ci.yml 实为 11 个 gate/build/smoke 等 job、无 package-*/release-publish、installer/macos 仅 README 无 pack.sh，01:168 仍把 J9 写成打包行、01:172-176 门禁写「必须强制」；更重的是 03:23/05:48 规约 Ubuntu 22.04/glibc 2.35 而 CI 全 ubuntu-latest、deb.py:70 Depends 写 libc6>=2.35，基线无强制可产出在 22.04 装上跑不起的包——是否强制基线属发行架构裁定。|
|INS-94|确认|低|否|S|现有可钉|02:150-162 与 architecture.md:7-14 仍写宿主壳含 UI、payload.zst 入 RT_RCDATA、合并 exe Authenticode 防 SmartScreen，实际 setup_image.py:5-11 为 bootstrapper+ZIP-W stored+ZIP-P deflate+80B 尾块 overlay、cli.py:71-72 签名默认 unsigned；custom README:29 标 architecture 为「概念层」只部分缓解，02 §5 无此横幅，排查走错路但不直接致发行错误，故低。|
|INS-95|确认|中|否|S|现有可钉|portable README:7-15「必须包含」清单列 auravaio/auraasio/auravm 三桥+portable.dat+cnativeapi.dll，02:98-108/137、custom README:10、architecture:25/38/62 同用旧名，而规范名已是 auraasio_driver.dll（toolchain.py:21、windows README:39）、全仓无 portable.dat 实现、清单漏发行必需的 projectM 桥对（projectm.py:27-28）；照必含清单抽验会误报缺件且漏验真件，直接削弱发行抽验，故中。|
|INS-96|确认|低|否|S|现有可钉|分区文档（06:74-79、windows README:76-78）只述 --auto-start/三选一降级，bootstrapper.cpp:944-967/1037/1143-1182 的 --elevated-resume 须提权、payload 与 resume_options 双 SHA256 钉定、缺失/不符失败关闭及 VerifyTrustedPublisher 均未登记；但 06 为 2026-11-06 历史轮次记录、三选一指 UAC 拒绝（resume 前）与完整性失败关闭是不同阶段、协议在 docs/20 与 docs/40 有登记，故仅文档缺口降为低。|
|INS-97|确认|中|否|S|需新建|windows README:30-38 只给命令、07:170-177 编排步骤无哈希比对，均未写改向导须 --build-installer 并比对向导 app.so 哈希、pack 输入是 staging、打包后抽验包内 app.so、四件与上轮比哈希；release_plan.py:162 编排强制 --build-installer 只保编排路径，直调 pack（cli.py:65 可选、缺省复用旧向导）正是 r56 旧向导事故路径，纪律缺文档防线可致发行错误，故中。|
|INS-98|确认|低|否|S|现有可钉|01:85 deb 带 _{BUILD} 与 01:105、naming.py:105 无 BUILD 自相矛盾，01:87 flatpak 带 -{VERSION} 与 installer README:78、flatpak yml:12 注释无版本名不符，installer README:84 macOS `-macOS.dmg` 与 01:94/04:72/macos README:9 `-macOS-Universal.dmg` 不符，README:72-84 矩阵缺 Windows driver zip、Linux driver deb/tar.gz 与三件总则对不上；纯命名表漂移，故低（naming 单测已钉真相）。|
|INS-99|确认|低|否|S|需新建|shared/README:7-17 描述 assets/license/metadata 目录，实际 installer/shared 仅 README+version_resolver.py（installer README:26-30 目录树同错）；linux deb/appimage/driver/portable README 分别称 build_*.sh「由 ../pack.sh 调用」，而 pack.sh:2-6 明示转发 pack.py→packkit、旧 .sh 未被调用，deb README:3 还称输入 dist/AuraDSP-Linux-x64/、appimage README:28-40 树形自相矛盾；照文档改旧脚本不生效，属维护陷阱但影响限文档面，故低。|
|INS-100|确认|低|否|S|现有可钉|02:122/131 示例 DisplayVersion=0.1.0.1、URLInfoAbout=github.com/AuraDSP/AuraDSP，而 install_engine.dart:428-444 代码注释明示 S4 裁定 DisplayVersion 用发行版 0.1.0、URL 为 github.com/li589/AuraDSP；纯示例过期，故低（wizard_logic_test:514 已钉 uninstallValues）。|
|INS-101|确认|低|否|S|无|05:56/102-111 与 02:178-182 仍写正式安装包未落地、只能预发布、阶段 W/C 未勾选，05:80 称 CI 八 job，与 installer README:7 已落地、ci.yml 11 job、01:175 十一 job 矛盾，installer README:20-25/125-131 目录与导航漏列 06 号文档；05/02 为历史规划但无状态横幅，读者易误判 Setup 不存在，故低。|
|INS-102|确认|低|否|S|无|snap README:23-31 写 command usr/bin/auradsp_app、extensions gnome、network/removable-media plugs，snapcraft.yaml:24-33 实为 bin/auradsp、无 extensions、plugs 含 desktop/wayland/x11/home 无 network；03:138-145 flatpak finish-args 还漏 yml:26/29-31 的 --device=dri 与 own-name/talk-name（03 snap plugs 与 yaml 一致）；两者均为预留清单，影响限误导维护，故低。|

## 计数

- 确认 14 / 存疑 0 / 误报 0（共 14 条，INS-89～INS-102）。
- 新定级：高 **0** / 中 **4**（INS-90、93、95、97）/ 低 **10**（INS-89、91、92、94、96、98、99、100、101、102）。
- 需裁定：是 1（INS-93 glibc 基线是否强制）/ 否 13。
- 确认高标题：无。
