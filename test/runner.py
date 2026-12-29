#!/usr/bin/env python3
"""runner.py — AuraDSP 测试总入口

支持运行：
1. 全量引擎 smoke 测试: python test/runner.py --smoke
2. UI 自动化验证测试: python test/runner.py --ui [test_name]
3. Windows 性能回归（人工前台会话，四场景）: python test/runner.py --perf
4. Android 静态契约门禁（主机可跑，不连设备）: python test/runner.py --android
5. 默认全量验证 (smoke): python test/runner.py

单文件超时（TST1-26）：每类子进程都有墙钟上限，超时判 FAIL 并杀
进程树，不再无限挂死整批。默认 smoke/UI 各 1800s、perf 3600s；
--timeout 秒数统一覆盖，或环境变量 AURADSP_SMOKE_TIMEOUT_S /
AURADSP_UI_TIMEOUT_S / AURADSP_PERF_TIMEOUT_S 分别覆盖（<=0 关闭，
仅限人工调试，门禁环境不得关闭）。
"""

import argparse
import contextlib
import os
import subprocess
import sys
from datetime import datetime

# 子进程继承：GBK 控制台下 smoke/UI 脚本 print 含 '⟹'、替换字符等会
# UnicodeEncodeError 崩溃（2026-10-26 实测 smoke_rt_vendor_flags / smoke_d6_
# patch_ids / smoke_g7_1 / smoke_d4b_swallow / smoke_g7_5 / smoke_abi_consistency
# 均为编码崩溃而非断言失败），固定 UTF-8 输出编码。子进程在启动时读取本变量，
# runner 自身已初始化的 stdout 不受影响。
os.environ["PYTHONIOENCODING"] = "utf-8"

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEST_DIR = os.path.join(ROOT_DIR, "test")
SMOKE_DIR = os.path.join(TEST_DIR, "smoke")
UI_DIR = os.path.join(TEST_DIR, "ui")

# 构建产物自动注入（2026-12-15 业主口径）：跑冒烟不该要求在命令行先设一堆
# 环境变量。这里按 toolchain.json 的 artifacts 段把能解析到的产物写进环境，
# **已存在的不覆盖**（显式指定优先）。解析不到的跳过，对应 smoke 维持
# SKIP 语义，不误报 FAIL。
_ARTIFACT_REPORT = {}


def _inject_artifacts() -> None:
    """把 toolchain 登记的构建产物注入环境；失败静默（不影响跑测试）。"""
    try:
        sys.path.insert(0, os.path.join(ROOT_DIR, "tools", "lib"))
        import toolchain  # noqa: PLC0415
        applied = toolchain.export_artifacts_env()
        # projectM SDK 目录还要进 PATH（DLL 依赖解析需要）
        sdk_bin = toolchain.resolve_artifact("projectm_sdk_bin")
        if sdk_bin and sdk_bin not in os.environ.get("PATH", ""):
            os.environ["PATH"] = sdk_bin + os.pathsep + os.environ.get("PATH", "")
        _ARTIFACT_REPORT.update(applied)
        if sdk_bin:
            _ARTIFACT_REPORT["(PATH) projectm_sdk_bin"] = sdk_bin
    except Exception:  # noqa: BLE001
        pass


_inject_artifacts()

# M5（2026-10-29）平台标记：'windows' = 依赖 Win32 / 引擎 DLL / 注册表 / COM；
# 'any' = 纯源码扫描，可在任意平台运行。
# S1（2026-11-01）口径翻转：旧口径「未列出默认 windows」会让新加的跨平台
# smoke 在 Linux 上被静默 SKIP 造成假绿。现改为：PLATFORM_WINDOWS 显式列出
# 全部 Windows 专属 smoke（翻转时由旧注册表全量生成，行为与旧口径逐项等价），
# 未列出的 smoke 默认 'any'。新 smoke 若依赖 Windows，必须显式登记到
# PLATFORM_WINDOWS；能在 Linux 跑通的既有 smoke，从 PLATFORM_WINDOWS 摘除即可。
PLATFORM_ANY = {
    # RV22-TST-04/05: 跨平台 API / 纯源码扫描，Linux CI 也要跑
    "smoke_latency_components.py",
    "smoke_vst2_cancel_contract.py",
    "smoke_platform_isolation.py",
    # T11（2026-12-17）：整脚本 SKIP=exit 2 与 runner 计数契约。
    "smoke_skip_contract.py",
    # T8（2026-12-17）：扫描/预检宿主隔离源码契约（跨平台可跑）。
    "smoke_plugin_scan_host_isolation.py",
    # T10（2026-12-17）：链顺序三缓冲源码契约（跨平台可跑）。
    "smoke_chain_order_atomic.py",
    # H-3（2026-12-18）：控制线程不得直写空间组件 RT 独占状态（纯源码扫描）。
    "smoke_rt_state_write_contract.py",
    # H1（2026-12-25 复审）：三桥插件槽导出与 stop 销毁互斥（纯源码扫描）。
    "smoke_bridge_plugin_slot_lock_contract.py",
    # H4（2026-12-25 复审）：VAIO/VM stop quarantine 恢复路径（纯源码扫描）。
    "smoke_bridge_stop_quarantine_recovery.py",
    # B11（2026-12-25 复审低项）：原生/工具侧 L10/L11/L13/L15/L16/L19/L20 契约。
    "smoke_review_12_25_low_contract.py",
    # PLG-04（2026-12-12）：编辑器隔离时状态推送失败必须拒绝打开，
    # 纯源码扫描（只用 pathlib/sys），跨平台可跑。
    "smoke_plugin_iso_push_contract.py",
    # D-2 assets 门禁端到端反向验证（2026-12-12）：在临时 git 仓库构造违规，
    # 只依赖 git 与标准库，跨平台可跑。
    "smoke_assets_gate_reverse.py",
    "smoke_layout_contract.py",
    # T15（2026-12-17 复审 finding-2/3）：UI 自动化隔离/所有权源码契约
    # （纯源码扫描，跨平台可跑；运行期证据需 Windows UI 实跑）。
    "smoke_ui_isolation_contract.py",
    # finding-8 回归：帧统计纯函数契约（跨平台，不依赖 projectM/GPU）。
    "smoke_milkdrop_frame_stats_contract.py",
    # runner 资源锁行为回归（2026-12-12）：独占锁互斥、陈旧清理、CPU 空载等待
    "smoke_runner_lock.py",
    # tools/ 与 test/ 顶层结构契约（2026-12-12）：防止散落文件回潮
    # PLT-01/P-085：影子槽指针 acquire/release 发布契约，纯源码扫描。
    "smoke_shadow_publish_contract.py",
    # Task 13：Windows 监听与可视化释放契约，纯源码扫描。
    "smoke_viz_lifecycle.py",
    # Task 19：受控 PCM 经真实原生 FFT/频带路径；engine_artifact 解析产物，
    # 不访问音频设备或驱动，产物缺失时自 SKIP。
    "smoke_viz_controlled_signals.py",
    # 本地远程/应急工具安全门：分块哈希、PS1 解析退出码、应急脚本静态守卫。
    "smoke_remote_tooling.py",
    # 进度小窗隔离纪律（2026-11-24）：纯源码 + 本地行为，无显示依赖。
    "smoke_progress_ui.py",
    "smoke_dart_platform_quarantine.py",
    # r44 S4（2026-11-17）：测试页三段化结构门禁（WaveSource/传输
    # 协议/状态保留路径/三卡布局），纯源码扫描，任意平台可跑。
    "smoke_dart_test_wave.py",
    # 登记完整性自检（2026-11-24 审查 F-1）：磁盘 smoke 与执行清单差集。
    "smoke_runner_registry.py",
    "smoke_apo_engch_truncate.py",
    "smoke_dart_r46_display_list.py",
    "smoke_r47_vb_channel_discipline.py",
    "smoke_module_abandon_contract.py",
    "smoke_r47_vaio_selfheal.py",
    "smoke_r47_input_metering.py",
    "smoke_r49_mc_stage_meters.py",
    "smoke_r49_vb_testfile_channels.py",
    "smoke_dart_chcap_authority.py",
    # S2（2026-11-01）：Linux 源表闭包门禁，纯文本/源表扫描，任意平台可跑。
    # 2026-11-20 重校：源表改从 CMake 派生（初版按 D-7 裁剪建模，已随
    # 2026-11-02 插件宿主立项过期），真实闭包 134 文件 + 可达头 66 纳入扫描。
    "smoke_linux_source_table.py",
    # Batch 1 B1-T2（2026-12-03）：Android CMake 编译闭包与 NDK 合约门禁。
    "smoke_android_source_table.py",
    # M-A2/M-A3/B5 补登（2026-12-04，review finding-5）：三个 Android 契约
    # 门禁此前只在磁盘、未入执行清单——纯源码/资源扫描，任意平台可跑。
    "smoke_android_capture.py",
    # AND-01（2026-12-13）：Root 守护进程对端鉴权——源码接线 + 主机 JVM 行为
    # 夹具（真实 PeerAuth.java，带反向对照）+ 入库 dex 新鲜度代理；缺 javac
    # 时行为夹具 SKIP。纯源码/文件检查为主，任意平台可跑。
    "smoke_android_daemon_peer_auth.py",
    "smoke_android_resource_pack.py",
    "smoke_android_runtime_base.py",
    # AND-48（2026-12-29）：Android 备份白名单契约（Manifest + 两份 XML 规则）。
    "smoke_android_backup_policy.py",
    # M-A5 发版工程化（2026-12-04）：installer/android 套件、CI J9、签名
    # 口径与 runner 注册的静态契约；纯源码/文本扫描，任意平台可跑。
    "smoke_android_installer_contract.py",
    # 五域审查 P0（2026-12-05）：效果库 HAL 契约——setParameter 的 tag 路由、
    # 数据面容量/分块规则、引擎几何钉死；静态契约 + 主机夹具（无 C++ 编译器
    # 时该段自 SKIP），不依赖 NDK/adb。
    "smoke_android_hal_contract.py",
    # 五域审查 P0（2026-12-05）：效果库引擎包装层（AuradspEngine）的主机行为
    # 夹具——现场把真实包装层源码接到真实引擎产物上跑，验证几何钉死与重开
    # 不自锁；缺引擎产物或 C++ 编译器时 SKIP，不依赖 NDK/adb。
    "smoke_android_hal_engine_host.py",
    # 五域审查 T5（2026-12-05）：效果库 registrar（AidlEffectBase）锁模型的主机
    # 并发夹具——现场把真实 registrar 源码接到垫片 AIDL/fmq 上跑 9 个场景（控制
    # 面不被数据面挡住、慢参数不卡音频、RESET 与 process 互斥、close 不死锁、
    # close 期间 open 被拒），带反向对照（修复前源码必须变红）；Linux 上追加
    # ThreadSanitizer。缺 C++ 编译器时 SKIP，不依赖 NDK/adb。
    "smoke_android_hal_lock_model.py",
    # 五域审查 T9（2026-12-05）：Android JNI 泵几何钉死主机夹具——现场把真实
    # 泵源码接到真实引擎产物上跑，验证 channels.count 的 pending 不被泵激活、
    # 泵固定按立体声处理或直通，含对 a883f077 的反向对照；缺引擎产物或
    # C++ 编译器时 SKIP，不依赖 NDK/adb。
    "smoke_android_jni_geometry.py",
    # 五域审查 T3（2026-12-05）：带期望几何的块入口不被外来 pending 改宽——
    # 效果库 HAL 几何钉死所依赖的引擎语义。ctypes 引擎产物活体，Windows 与
    # Linux 均已实测，故登记为跨平台（双登记 WINDOWS/LINUX 会被判成 Windows
    # 专属而在 Linux 上静默 SKIP）；引擎产物缺失时自 SKIP，含内置反向自检。
    "smoke_geometry_pin.py",
    # P-087/P-088（2026-12-13，审查登记 PLT-09）：gmem 区表账目与耗尽可诊断。
    # 主机夹具直接驱动真实分配器，Windows 与 Linux 均已实跑（Windows 用 4 行
    # 的小上限走满表路径，Linux 走无上限分支），含反向对照；引擎级耗尽测量
    # 只对 Windows 引擎产物做（子进程里量各载入形态的耗尽点），Linux 上自
    # SKIP。缺 C 编译器时夹具段自 SKIP。
    "smoke_gmem_region_table.py",
    # TLS-149（2026-12-13）：校准换算器每个采样率各自拟合、逐段回读并登记偏差；
    # 库内报告带 48k 三列且 48k 偏差与 44.1k 同量级。纯源码 / 文件检查任意
    # 平台可跑；行为段需 numpy / scipy，缺失时自 SKIP。含反向对照与两个变异副本。
    "smoke_cal2vdc_48k_readback.py",
    # ADR-012 §4.3 补件（2026-11-20）：Linux 音频模式三 id 语义 + 设置页
    # OS 门控、Linux 插件能力现行边界（2026-11-02 立项后口径）。纯源码
    # 扫描，任意平台可跑。
    "smoke_audio_modes_linux.py",
    # Batch 1 C-01/E-01: real ABI subprocesses at low/near-neighbor rates.
    "smoke_asrc_safety.py",
    "smoke_linux_plugin_ui.py",
    # S1（2026-11-01）：Linux 引擎信号链功能门禁（产物缺失时自 SKIP）。
    "smoke_linux_engine_process.py",
    # S4 补强（2026-11-01）：同步工具与 CI 骨架门禁，两平台可跑。
    "smoke_sync_artifacts_tool.py",
    # 全库审查 R15（2026-12-07）：发布清单必须递归覆盖 bundle 的 lib/——
    # Linux 引擎/插件宿主在那里才是 App 的实际搜索路径。临时目录自造
    # 产物，两平台可跑。
    "smoke_dist_manifest_recursive.py",
    # R15 残余（2026-12-09）：归档内产物与包内清单的一致性
    # （--check-archive）。临时目录自造产物并打包，两平台可跑。
    "smoke_dist_manifest_archive.py",
    # 全库审查 R10–R16（2026-12-07）：部署/解锁工具的纯逻辑与纯文本不变量
    # （模块 id 白名单、图案脱敏、凭据 stdin 通道、锁屏冲突、boot id、
    # customize.sh 覆盖安装分支）。不需要设备与 adb，两平台可跑。
    "smoke_android_deploy_hygiene.py",
    # 2026-12-07 B2：插件位数判定必须区分「未知」——扫描器曾把读不出的
    # 二进制判成 32 位并直接 return，插件因此"显示 32 位且永远挂不上"。
    # 纯源码审计 + 逻辑表驱动，无设备、无编译器，两平台可跑。
    "smoke_plugin_bitness_truth.py",
    # 2026-12-07（业主实测）：Windows 上扫到 Linux 插件被判成「32 位不兼容」。
    # 三态 0（读不出）里必须分出「外来平台」与「文件损坏」；外来平台文案
    # 不得出现 32 位字样，Dart 侧须按 binaryPlatform 分类而非匹配错误文本。
    # 纯源码审计 + 逻辑表驱动，无设备、无编译器，两平台可跑。
    "smoke_plugin_platform_truth.py",
    # PLG-57（2026-12-28）：ARM64 原生宿主与架构路由——源码/构建/分发清单
    # 不变量 + Windows 合成 PE 行为（非 Windows/缺引擎时行为段自 SKIP）。
    "smoke_plugin_arm64_host.py",
    # 2026-12-07 UI 测试体系：录制 → 场景脚本 → 生成测试的离线链路契约。
    # 这条链路一旦失守会静默失效（坐标全偏或跑不起来），不报错的坏比报错
    # 的更危险。含端到端实跑（采集器 → 生成器），无设备、无编译器可跑。
    "smoke_ui_trace_contract.py",
    # 2026-12-13 UI 测试体系 S6：性能基线汇总器（ui_perf_report.py）口径门。
    # 汇总器出错不报错、只给一份看着合理的错数，之后还被拿去当基线和
    # 「覆盖率 ≥ 90%」的判据。钉事件名与 Dart 发射端一致、自检未被掏空、
    # 命令行端到端（期望值在门里独立手算）。纯 Python，两平台可跑。
    "smoke_ui_perf_report.py",
    # 2026-12-07 P1：挂载前预检（auradsp_plugin_probe）的接线与隔离语义——
    # 预检一旦退回进程内加载就失去意义（插件崩会把引擎带走）。
    "smoke_plugin_probe_api.py",
    "smoke_ci_workflow.py",
    # 子进程输出解码口径（2026-12-11）：文本模式 subprocess 必须显式
    # 给 encoding=/errors=，否则中文 Windows 上按 GBK 解码 UTF-8 会抛
    # UnicodeDecodeError 并把子进程输出丢掉（假红）。两平台可跑。
    "smoke_subprocess_encoding.py",
    # RT 状态纪律（2026-12-11，R-03 销项）：参数钩子不得直写 RT 线程每块
    # 读改写的状态；autogain 复位走「控制线程发请求、RT 消费」。两平台可跑。
    "smoke_rt_state_discipline.py",
    # S5b（2026-11-02）：XDG 目录规范源码守护，两平台可跑。
    "smoke_xdg_paths.py",
    # 全修轮次（2026-11-08）：调试体系两门禁自 WINDOWS 集移入——均为
    # 纯源码扫描（吞异常口径 R1–R4 + print/debugPrint 禁令），此前
    # Linux CI J3 只 SKIP 不实跑，覆盖是假的（图集 R3 违规漏网实证）。
    "smoke_d4b_swallow.py",
    "smoke_debug_policy.py",
    # APO 参数块布局漂移门（2026-11-10，APO 立项 P1）：生成器
    # --check + ApoShared.h 手写布局交叉断言，纯源码/脚本，两平台可跑。
    "smoke_apo_param_layout.py",
    "smoke_apo_plugin_layout.py",
    # ASIO 跨进程契约（r61 S5）：参数块（App 写/驱动读/seq 门/去
    # 假会话）与遥测块（v2 频谱/版本接受域/Dart 偏移对位）。
    # 纯源码扫描，两平台可跑。
    "smoke_asio_driver_params.py",
    "smoke_asio_telemetry_contract.py",
    "smoke_audit_rulings_contract.py",
    # 跨进程字符串参数承载契约（2026-12-11）：ASIO 共享块里的字符串型参数
    # （graph.order 等）若落进 loader 的数值分支，会被 atoi 解析成 4 字节、
    # 引擎判畸形拒收 → 参数静默不生效（实测：App 设的链顺序在 ASIO 路径
    # 从未生效）。本门禁钉 loader 列表 ⊇ App 载荷集 ⊆ 引擎字符串承载集，
    # 并带反向自检。纯源码扫描，两平台可跑。
    "smoke_asio_string_params.py",
    "smoke_vaio_capture_mute_contract.py",
    "smoke_vaio_processed_ring_contract.py",
    "smoke_vb_bridge_contract.py",
    # ENG-03 阶段2（2026-12-22）：流边界通知桥/驱动接线契约——可选解析
    # 不入必备门（旧引擎 DLL 降级跳过）+ 三桥 test_start / ASIO 驱动
    # start 调用点。纯源码扫描，两平台可跑。
    "smoke_stream_boundary_bridge_contract.py",
    "smoke_apo_transit_contract.py",
    # r43 门禁（2026-11-17）：apo_config ACL 接管必须合并原 DACL
    # （整表替换剥服务 ACE → 默认端点不可读 → 全机无声）+ props
    # clear 删不存在值不得误判失败。纯源码形状，两平台可跑。
    "smoke_apo_config_acl_props.py",
    "smoke_round5_forensics.py",
    "smoke_round6_vaio_unmap.py",
    # VAIO 时钟帧格门（2026-11-12，白噪声专项 S3）：宿主编译真实
    # VirtualClock 实跑帧格不变量 + 量化/钳制源码断言，两平台可跑
    # （无宿主编译器时 SKIP）。
    "smoke_vaio_clock_grid.py",
    "smoke_vaio_formats.py",
    # WIN-21 捕获格式锁与读端换算门（2026-12-13）：捕获 pin 只发布
    # 48k/2ch/float32、交集严格拒绝偏离提案、读端按环几何线性插值；
    # 宿主编译真实 AuraCaptureConvert.h 实跑音高/声道/位深断言。
    "smoke_vaio_capture_lock.py",
    # VAIO 环回分析脚本口径门（2026-12-13，C4/B7 验收判据）：转跑
    # vaio_bridge_loopback_analyze.py --self-test（已知失真读数、-80dB
    # 判据边界、字节序颠倒反向对照），纯 Python，两平台可跑。
    "smoke_vaio_loopback_analyze.py",
    # win_env_sanitize 环境块截断门（2026-11-11）：合成缓冲实测
    # parse_block 在双 NUL 终止符处截断（幻影条目不得入净化结果），
    # 纯 Python，两平台可跑。
    "smoke_win_env_sanitize.py",
    # 随包 ps1 BOM 编码门（资源计划 Stage 0，2026-11-12）：无 BOM
    # 的 UTF-8 ps1 在 PS 5.1 按 GBK 误读可致解析期死亡（ASIO 注
    # 册脚本实测），纯 Python，两平台可跑。
    "smoke_ps1_bom.py",
    # 第七轮项 6 契约门（2026-11-11）：VAIO 泵格式切换重同步
    # （一致性快照/帧长变化游标重对齐/fmtResyncs）+ 驱动 SetFormat
    # 发布几何，纯源码扫描，两平台可跑。
    "smoke_round7_vaio_fmt.py",
    # EEL 手册防漂移（2026-11-08）：手册条目 ↔ VM fnTable1 存在性 +
    # 定长签名个数 + 宿主环境条目齐备，纯源码扫描，两平台可跑。
    "smoke_eel_manual.py",
    # 多声道 EEL 脚本级（2026-11-09，方案 B）：引擎 ctypes 活体，
    # 两平台可跑（产物缺失时 engine_artifact 自行报错口径同其他引擎门禁）。
    "smoke_liveprog_mc.py",
    "smoke_liveprog_mc_stress.py",
    "smoke_liveprog_mc_examples.py",
    # APO 导入多声道脚本实测（2026-12-21，APO-IMP-1 S3）：加载 Dart 生成器
    # 产出的多声道夹具，断言 8ch/6ch/4ch 的槽位映射与 APO 语义一致。
    "smoke_apo_multichannel.py",
    # DDC 解析/文件门回归（2026-11-20，V-02/V-03/V-04）：引擎 ctypes
    # 活体 + 内嵌 C 直测，两平台可跑（产物/编译器缺失时内部 SKIP）。
    "smoke_ddc_parser_guard.py",
    # TST1-27（2026-12-12）：18 件纯源码门自 PLATFORM_WINDOWS 迁入——
    # 无 ctypes/Win32/产物依赖，此前 Linux CI 永不执行、Windows CI 又
    # 不跑 smoke 套件；逐个在 Linux 实跑通过后迁移。
    "smoke_apo_loadengine_clear.py",
    "smoke_apo_mode_retry.py",
    "smoke_asio_stop_contract.py",
    "smoke_capture_auto_channels.py",
    "smoke_d5_slot_timeout.py",
    "smoke_dis3_throttle.py",
    "smoke_freeverb_width_contract.py",
    "smoke_iir_shadow_contract.py",
    "smoke_ins1_resume_fail_closed.py",
    "smoke_lsp125_plugin_licenses.py",
    "smoke_lsp3_plugin_standalone.py",
    "smoke_lsp4_resource_fail_closed.py",
    "smoke_lsp68_plugin_platform.py",
    "smoke_vaio_monitor_gate_contract.py",
    "smoke_vaio_retry_cancel.py",
    "smoke_vb_geometry_convergence.py",
    "smoke_vb_replace_backfill.py",
    "smoke_vb_viz_merge_gate.py",
    # TST1-04（2026-12-12）：此前不在任何平台集合、靠默认 any 兜底的
    # 两件显式登记（remote_security 纯静态门；pcm_tap 引擎 ctypes
    # 活体、产物缺失自 SKIP，与 geometry_pin 同口径）。
    "smoke_remote_security.py",
    "smoke_pcm_tap.py",
    # 版本一致性：纯文件解析，跨平台
    "smoke_version_lines.py",
}

# Android 静态契约门禁（2026-12-04，M-A5 发版工程化）：这些门禁扫描源码/
# 工作流/打包脚本，不依赖 adb、不连真机，因此仍登记在 PLATFORM_ANY，随
# 全量 --smoke 在任意主机执行；`--android` 只是把它们单独拎出来跑，方便
# Android 改动做快速自检。设备冒烟尚未接入（2026-12-04 裁定：暂不做）。
ANDROID_SMOKES = {
    "smoke_android_source_table.py",
    "smoke_android_capture.py",
    "smoke_android_daemon_peer_auth.py",
    "smoke_android_resource_pack.py",
    "smoke_android_runtime_base.py",
    # AND-48（2026-12-29）：Android 备份白名单契约（Manifest + 两份 XML 规则）。
    "smoke_android_backup_policy.py",
    "smoke_android_installer_contract.py",
    "smoke_android_hal_contract.py",
    "smoke_android_hal_engine_host.py",
    "smoke_android_hal_lock_model.py",
    "smoke_android_jni_geometry.py",
    # TST1-04：deploy_hygiene 是 Android 部署/解锁静态门，此前漏登记
    # 本集，--android 子集漏跑（全量仍经 PLATFORM_ANY 执行）。
    "smoke_android_deploy_hygiene.py",
}

# PLATFORM_LINUX（2026-11-01，测试补强轮）：与 PLATFORM_WINDOWS 对称的
# 显式标记 —— 只在 Linux 有意义的门禁（ELF 导出集 / PulseAudio 通路 /
# Linux bundle 布局）。runner 按当前平台自动切换：非 Linux 主机上
# 这些条目计 SKIP 而不是误跑或误红。
PLATFORM_LINUX = {
    "smoke_linux_engine_exports.py",
    "smoke_linux_pulse_output.py",
    "smoke_linux_bundle_layout.py",
    "smoke_linux_virtual_sink.py",
    # S5a 真机补强（2026-11-02）：snd-aloop 加载后验证 driver 回环采集链路。
    "smoke_linux_driver_loopback.py",
    # 二期 A3（2026-11-02）：ALSA 专家模式源码不变量 + libasound 活体契约。
    "smoke_linux_alsa_backend.py",
    # 二期插件阶段四（2026-11-02）：插件宿主源码不变量 + CLAP 全链活体。
    "smoke_linux_plugin_host.py",
    # Part I Q1（2026-11-10）：逐槽故障闩锁——加载闩锁活体 + 隔离宿主崩溃外墙。
    "smoke_plugin_fault_latch.py",
    # PM-LNX-1 P4（2026-12-08）：projectM 桥 GLX 活体契约（Xvfb/桌面
    # 会话下实跑，无 DISPLAY 或桥缺失时自 SKIP）。
    "smoke_projectm_bridge_runtime_linux.py",
}

PLATFORM_WINDOWS = {
    "smoke_convolver_spectrum.py",
    "smoke_chain_meter.py",
    "smoke_convolver.py",
    # T2（2026-12-17）：convolver.mix/enable 写侧 jdsp_lock 契约（纯源码）。
    "smoke_convolver_lock_contract.py",
    "smoke_guard_flow.py",
    "smoke_liveprog.py",
    "smoke_liveprog_gmem.py",
    # P-076..P-079（2026-12-10）：gmem 偏移/跨度、结构体指针与 region 句柄守卫。
    "smoke_liveprog_gmem_guards.py",
    # P-080..P-082（2026-12-10）：47 资产 ×4 采样率编译/处理矩阵、
    # 声道/流/采样率探针、复杂/诡异/非法脚本。
    "smoke_liveprog_assets_matrix.py",
    "smoke_eel_matrix_safety.py",
    # P-074（2026-12-04）：IIRBandSplitter varparm 参数门卫，子进程隔离崩溃回归。
    "smoke_liveprog_iir_guard.py",
    "smoke_viz_lowfreq.py",
    "smoke_viz_multichannel.py",
    "smoke_latency_probe.py",
    "smoke_block1056.py",
    "smoke_plugin_host.py",
    "smoke_plugin_host_process.py",
    "smoke_plugin_host_editor.py",
    "smoke_plugin_izotope_setproc.py",
    "smoke_three_key_plugins.py",
    "smoke_plugin_pdc.py",
    "smoke_aud01_pdc_repro.py",
    "smoke_plugin_bus.py",
    "smoke_plugin_chain.py",
    "smoke_plugin_chain_stages.py",
    "smoke_plugin_channels.py",
    "smoke_plugin_metadata.py",
    "smoke_plugin_arch_detect.py",
    # VST2 64/32 位（2026-11-03）：自建探针，无外部插件依赖。
    "smoke_plugin_vst2.py",
    # 同套断言走进程外（x64 沙箱 + x86 位桥 + 重载清环）。
    "smoke_plugin_vst2_process.py",
    "smoke_win32_plugin_host.py",
    "smoke_multislot_and_stages.py",
    "smoke_cross_mode_consistency.py",
    "smoke_plugin_prime_no_double_send.py",
    "smoke_plugin_chain_enable.py",
    "smoke_plugin_bypass_lifecycle.py",
    "smoke_vm_plugin_load_fast.py",
    "smoke_plugin_host_priority.py",
    "smoke_plugin_quarantine.py",
    "smoke_config_and_matrix.py",
    "smoke_mc_channel_levels.py",
    "smoke_rt_vendor_flags.py",
    "smoke_dll_dirs.py",
    "smoke_d2_rt_drain.py",
    "smoke_d3_vaio_pump_wait.py",
    "smoke_b1d_comp_startup.py",
    "smoke_d1_latency_sr.py",
    "smoke_d7_asrc_consistency.py",
    # smoke_d4b_swallow.py：2026-11-08 移至 PLATFORM_ANY（见文件头各
    # 集合），故自 PLATFORM_WINDOWS 摘除。
    "smoke_d6_patch_ids.py",
    "smoke_sr_rate_alignment.py",
    "smoke_eq_response.py",
    "smoke_liveprog_response.py",
    "smoke_latency_real_resource.py",
    "smoke_g7_1_viz_mirror.py",
    "smoke_g7_2_bridge_abi.py",
    "smoke_g7_5_bridge_exports.py",
    "smoke_e4_stage16_crossmode.py",
    "smoke_abi_consistency.py",
    "smoke_bridge_unified_abi.py",
    "smoke_release_strings.py",
    "smoke_apo_engine_binary.py",
    "smoke_apo_engine.py",
    "smoke_apo_plan.py",
    "smoke_apo_doctor.py",
    "smoke_ir_block_jitter.py",
    "smoke_eq_viz_tap.py",
    "smoke_mc_viz_taps.py",
    "smoke_bassmono.py",
    "smoke_haas.py",
    "smoke_spatial.py",
    "smoke_spatial_binaural.py",
    "smoke_exciter.py",
    "smoke_exciter_even.py",
    "smoke_fx_gain.py",
# 默认 2ch 链平直不变量（业主裁定 2026-12-11，ADR-015）：全部效果关闭
# （含限幅器开关）、无插件/脚本时链必须平直。私有引擎实例实测，不走
# 共享参数块。Windows 运行期实测（需引擎 DLL），平台分类 PLATFORM_WINDOWS。
    "smoke_default_chain_flat.py",
    "smoke_arbmag.py",
    "smoke_arbmag_freqpoints.py",
    "smoke_dll_search_order.py",
    "smoke_oversample_latency.py",
    "smoke_psycho_mc.py",
    "smoke_factory_presets.py",
    "smoke_reverb_rate_consistency.py",
    "smoke_comp_workblock_depth.py",
    "smoke_mc_comp_gr.py",
    "smoke_post_trim_scope.py",
    "smoke_string_readback.py",
    "smoke_gate_deesser.py",
    "smoke_deesser.py",
    "smoke_front_state_reset.py",
    "smoke_dyneq.py",
    "smoke_mp3.py",
    "smoke_vm_detect.py",
    "smoke_vm_pump.py",
    "smoke_vm_bridge.py",
    "smoke_vm_protect.py",
    "smoke_vm_parallel.py",
    "smoke_apo_inspect.py",
    "smoke_apo_register.py",
    "smoke_apo_selftest.py",
    "smoke_asio_probe.py",
    "smoke_asio_tone.py",
    "smoke_asio_driver.py",
    "smoke_asio_driver_channel_map.py",
    "smoke_asio_bridge.py",
    "smoke_asio_multichannel.py",
    "smoke_asio_restart_threads.py",
    "smoke_vaio_bridge.py",
    # AuraVAIO 声道模式协商契约（2026-11-05）：countMode=auto/manual 下
    # channels.count 的有效档位回读与非法值拒绝。
    "smoke_vaio_channel_mode.py",
    "smoke_channel_map.py",
    "smoke_crossfeed.py",
    "smoke_basspsycho.py",
    "smoke_filter.py",
    "smoke_loudness.py",
    "smoke_tube.py",
    "smoke_stereo.py",
    "smoke_shelf.py",
    "smoke_input.py",
    "smoke_bass.py",
    "smoke_comp.py",
    "smoke_comp_band_order.py",
    "smoke_comp_race.py",
    "smoke_ddc_race.py",
    "smoke_liveprog_race.py",
    "smoke_limiter.py",
    "smoke_lookahead_limiter.py",
    "smoke_limiter_final_gate.py",
    "smoke_pool_race.py",
    "smoke_dynamic_gr_and_gate.py",
    "smoke_multichannel_discrete.py",
    "smoke_effects_allparams.py",
    # smoke_debug_policy.py：2026-11-08 移至 PLATFORM_ANY，自本集摘除。
    "smoke_oversample_aliasing.py",
    "smoke_reverb.py",
    "smoke_wp0_scaffold.py",
    "smoke_reverb_boundary.py",
    "smoke_mc_reverb.py",
    "smoke_reverb_native_params.py",
    "smoke_spatial_fdn_removed.py",
    "smoke_mc_comp_persch.py",
    "smoke_mc_comp_rate.py",
    "smoke_stream_boundary.py",
    "smoke_mc_comp_dual_table.py",
    "smoke_mc_comp_binaural_rate.py",
    "smoke_bass_mode_resend.py",
    "smoke_ins4_package_signature_gate.py",
    "smoke_freeverb_width_widen.py",
    "smoke_mc_chain_consistency.py",
    "smoke_mc_eq_persch.py",
    "smoke_bassmono_pairs.py",
    "smoke_postgain_persch.py",
    "smoke_channel_switch_reset.py",
    "smoke_channel_mask_default_follow.py",
    "smoke_spatial_style_custom.py",
    "smoke_eq_freq_clamp.py",
    "smoke_vb_8x8_budget.py",
    "smoke_silence_gate.py",
    "smoke_graph_order.py",
    "smoke_ddc.py",
    "test_editor_topology.py",
    "probe_component.py",
    "test_cross_system_verify.py",
    # T14（2026-12-17）：引擎守卫（NaN/钳位 + 边界参数）从 VST3 门禁拆出，
    # 只依赖引擎 DLL，不随插件夹具缺失连带跳过。
    "smoke_engine_guards.py",
    "bench_scan_c2.py",
    "bench_load_async_c3.py",
    "test_editor_size_c4.py",
    # TST1-04：projectM Windows 桥运行时门（WGL 隐藏窗口 + 桥 DLL），
    # 此前无平台集合、Linux 上靠 env 缺失自 SKIP 计 PASS；显式登记
    # WINDOWS 后非 Windows 主机由 runner 明示 SKIP 单列。
    "smoke_projectm_bridge_runtime.py",
    "smoke_milkdrop_render.py",
}

if sys.platform.startswith("win"):
    CURRENT_PLATFORM = "windows"
elif sys.platform.startswith("linux"):
    CURRENT_PLATFORM = "linux"
elif sys.platform == "darwin":
    CURRENT_PLATFORM = "macos"
else:
    CURRENT_PLATFORM = "other"


def required_platform(smoke_file):
    if smoke_file in PLATFORM_ANY:
        return "any"
    if smoke_file in PLATFORM_WINDOWS:
        return "windows"
    if smoke_file in PLATFORM_LINUX:
        return "linux"
    return "any"  # S1 翻转后的默认：未登记者按跨平台处理，禁止静默 SKIP


def platform_supported(required):
    return required == "any" or required == CURRENT_PLATFORM


# ---------------------------------------------------------------------------
# 资源锁：独占 CPU 的 smoke（2026-12-12）
#
# 问题：smoke_vm_parallel 这类用例断言**墙钟性能**（8 组 × 250µs 假插件成本，
# 并行应 <60% 串行；straggler fan-in 2ms 截止）。runner 虽按文件串行执行，
# 但同机上的其它工作负载（并行构建、其它测试进程、CI runner 上的邻居）
# 会抢 CPU，导致 worker 来不及在 fan-in 截止前认领分组而失败：
#     "worker did not claim g7 before fan-in timeout"
# 本机实测：灌 8 个忙进程即可稳定复现，不灌则必过。
#
# 这类用例**单独跑必过、全量跑偶发红**，是最容易误判成回归的形态。
# 处理方式：标记为独占，运行前拿一次跨进程锁并等到机器空载。
#
# 锁是**建议性**的（advisory）：只在 runner 之间互斥，挡不住用户手动开的
# 构建。因此拿到锁后再等一次「CPU 空闲」确认，两者都满足才开跑。
# ---------------------------------------------------------------------------

EXCLUSIVE_SMOKES = {
    # 断言并行加速比与 straggler fan-in 截止（墙钟敏感）
    "smoke_vm_parallel.py",
}

_CPU_IDLE_SAMPLE_S = 0.25
# 默认只等 20s：够等一个相邻 smoke 收尾，又不至于让一次全量跑多耗几分钟。
# 机器真的长时间繁忙时，等到底也没意义——明确警告「墙钟断言可能不稳」
# 比静默等 90s 更有用（使用者据此判断这条红是真回归还是环境噪音）。
# 可用 AURADSP_CPU_IDLE_WAIT_S 调大。
_CPU_IDLE_MAX_WAIT_S = 20.0
# 阈值取 0.15（15%）：该用例要的是「近满核可用」而非「平均不忙」。
# 实测 6 个忙进程在 16 核机上 GetSystemTimes 只报 0.245——全核平均会把
# 争用稀释掉，用 0.35 会误判为空载（实测正是如此，锁形同虚设）。
# 15% 意味着几乎只剩系统空转，才是墙钟断言能稳的条件。
_CPU_IDLE_THRESHOLD = 0.15


def _cpu_busy_ratio(sample_s=_CPU_IDLE_SAMPLE_S):
    """采样窗口内的平均 CPU 占用率（0..1）。取不到时返回 0.0（放行）。"""
    try:
        import time as _t
        if hasattr(_t, "process_time") and hasattr(_t, "perf_counter"):
            pass
        # Windows / POSIX 通用：用 psutil 不在依赖里，改用系统计数器
        try:
            if sys.platform.startswith("win"):
                import ctypes
                idle = ctypes.c_ulonglong()
                kern = ctypes.c_ulonglong()
                user = ctypes.c_ulonglong()
                ctypes.windll.kernel32.GetSystemTimes(
                    ctypes.byref(idle), ctypes.byref(kern), ctypes.byref(user))

                def snap():
                    i = ctypes.c_ulonglong()
                    k = ctypes.c_ulonglong()
                    u = ctypes.c_ulonglong()
                    ctypes.windll.kernel32.GetSystemTimes(
                        ctypes.byref(i), ctypes.byref(k), ctypes.byref(u))
                    return i.value, k.value + u.value
                i1, t1 = snap()
                _t.sleep(sample_s)
                i2, t2 = snap()
                di, dt = i2 - i1, t2 - t1
                return 0.0 if dt <= 0 else max(0.0, 1.0 - di / dt)
            # POSIX：读 /proc/stat
            def snap():
                with open("/proc/stat") as f:
                    parts = f.readline().split()[1:]
                vals = [int(x) for x in parts]
                idle = vals[3] + (vals[4] if len(vals) > 4 else 0)
                return idle, sum(vals)
            i1, t1 = snap()
            _t.sleep(sample_s)
            i2, t2 = snap()
            di, dt = i2 - i1, t2 - t1
            return 0.0 if dt <= 0 else max(0.0, 1.0 - di / dt)
        except Exception:  # noqa: BLE001
            return 0.0     # 拿不到就放行，不能让锁本身成为失败源
    except Exception:  # noqa: BLE001
        return 0.0


def wait_for_idle_cpu(max_wait_s=_CPU_IDLE_MAX_WAIT_S):
    """等到 CPU 占用持续低于阈值；超时返回 False（不阻断，只提示）。

    要求**连续两次**采样都达标：单次采样在负载波动时可能偶然很低，
    那会让锁形同虚设（实测 6 个忙进程时单采样曾报 0.245）。
    """
    import time as _t
    deadline = _t.time() + max_wait_s
    confirmed = 0
    while _t.time() < deadline:
        if _cpu_busy_ratio() <= _CPU_IDLE_THRESHOLD:
            confirmed += 1
            if confirmed >= 2:
                return True
        else:
            confirmed = 0
        _t.sleep(0.5)
    return False


@contextlib.contextmanager
def exclusive_resource(name, log=print):
    """跨进程独占锁 + CPU 空载等待。

    锁文件放 .tmp/locks/<name>.lock（.tmp 已 gitignore）。用 O_EXCL 创建，
    退出时删除；持有者崩溃留下的陈旧锁按 mtime 超过 timeout 判为失效。
    """
    import time as _t
    lock_dir = os.path.join(ROOT_DIR, ".tmp", "locks")
    os.makedirs(lock_dir, exist_ok=True)
    lock_path = os.path.join(lock_dir, f"{name}.lock")
    # timeout = 等待上限（拿不到就放行并警告）。
    # stale_after = 陈旧判据（持有者崩溃留下的锁），与等待上限**无关**：
    # 早期版本拿 timeout 当陈旧阈值，于是 AURADSP_LOCK_TIMEOUT_S=1 时
    # 刚被别人拿走的锁 1 秒后就被当成陈旧强删，互斥性直接失效（实测踩中）。
    timeout = float(os.environ.get("AURADSP_LOCK_TIMEOUT_S", "600"))
    stale_after = float(os.environ.get("AURADSP_LOCK_STALE_S", "3600"))
    deadline = _t.time() + timeout
    acquired = False
    waited = 0.0
    while _t.time() < deadline:
        try:
            fd = os.open(lock_path, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
            os.write(fd, str(os.getpid()).encode())
            os.close(fd)
            acquired = True
            break
        except FileExistsError:
            # 陈旧锁：持有者已退出（mtime 超过 stale_after）
            try:
                age = _t.time() - os.path.getmtime(lock_path)
                if age > stale_after:
                    os.unlink(lock_path)
                    log(f"  [lock] 清理陈旧锁 {name}（age={age:.0f}s）")
                    continue
            except OSError:
                pass
            if waited == 0:
                log(f"  [lock] 等待独占锁 {name} ...")
            _t.sleep(0.5)
            waited += 0.5
    try:
        if not acquired:
            log(f"  [lock] WARN 未能在 {timeout:.0f}s 内拿到 {name} 锁，"
                "继续执行（墙钟断言可能不稳）")
        else:
            wait_s = float(os.environ.get("AURADSP_CPU_IDLE_WAIT_S",
                                          str(_CPU_IDLE_MAX_WAIT_S)))
            if not wait_for_idle_cpu(wait_s):
                log(f"  [lock] WARN CPU 在 {wait_s:.0f}s 内未降到"
                    f" {_CPU_IDLE_THRESHOLD:.0%} 以下，墙钟断言可能不稳"
                    "（若因此变红，先确认机器是否在并行构建）")
            else:
                log(f"  [lock] 独占 {name}：CPU 已空载，开始执行")
        yield acquired
    finally:
        if acquired:
            try:
                os.unlink(lock_path)
            except OSError:
                pass


def list_smoke_tests():
    """`--list`：打印 smoke 清单与平台归属，不执行任何用例。

    T3（2026-12-12）：多平台支持的可见入口。配合 `--platform linux`
    可在 Windows 上预览 Linux 清单（CI 排查用），不需要真的跑。
    """
    print("=" * 72)
    print(f"  AuraDSP smoke 清单  (platform={CURRENT_PLATFORM})")
    print("=" * 72)
    buckets = {}
    for f in smoke_files:
        req = required_platform(f)
        buckets.setdefault(req, []).append(f)

    for req in sorted(buckets, key=lambda r: (r != "any", r)):
        files = buckets[req]
        runs = platform_supported(req)
        tag = "本平台执行" if runs else "本平台跳过"
        print(f"\n[{req}] {len(files)} 个（{tag}）")
        for f in sorted(files):
            mark = "  " if runs else "  -"
            print(f"{mark} {f}")

    total = len(smoke_files)
    runnable = sum(1 for f in smoke_files if platform_supported(
        required_platform(f)))
    print("\n" + "-" * 72)
    print(f"合计 {total} 个，本平台可跑 {runnable} 个，跳过 {total - runnable} 个")
    print("提示：--only <pattern> 定向执行；--platform linux 预览他平台清单")
    return 0


def _progress_ui(title, total=None):
    """按路径加载 tools/build/progress_ui.py 的 ProgressUI（进度小窗）。

    加载/构造任何失败都返回 None：小窗全程旁观，runner 照常跑
    （隔离纪律见 tools/build/progress_ui.py，2026-11-24）。
    """
    try:
        import importlib.util

        spec = importlib.util.spec_from_file_location(
            "auradsp_progress_ui",
            os.path.join(ROOT_DIR, "tools", "build", "progress_ui.py"))
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod.ProgressUI(title, total=total)
    except Exception:
        return None


def _resolve_timeout(env_name, default_s, override_s=None):
    """超时秒数解析：--timeout 覆盖 > 环境变量 > 默认；<=0 表示关闭。"""
    raw = override_s
    if raw is None:
        raw = os.environ.get(env_name)
    if raw is None or raw == "":
        return default_s
    try:
        value = float(raw)
    except (TypeError, ValueError):
        print(f"[WARN] {env_name}={raw!r} 非数字，按默认 {default_s}s")
        return default_s
    return value if value > 0 else None


def _kill_process_tree(proc):
    """杀整棵进程树（smoke 会再拉宿主/探针子进程，只杀直接子进程
    会留残留占槽）。Windows taskkill /T，POSIX 进程组 SIGKILL。"""
    if proc.poll() is not None:
        return
    try:
        if os.name == "nt":
            subprocess.run(
                ["taskkill", "/PID", str(proc.pid), "/T", "/F"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                timeout=30, check=False)
        else:
            import signal
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    try:
        proc.wait(timeout=30)
    except Exception:
        pass


def _run_timed(cmd, timeout_s, cwd=ROOT_DIR, env=None):
    """跑子进程并返回 (returncode, timed_out)。TST1-26：无超时时
    单点挂死拖死整批且 CI 外层整杀丢汇总定位。"""
    kwargs = {"cwd": cwd}
    if env is not None:
        kwargs["env"] = env
    if os.name == "nt":
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    proc = subprocess.Popen(cmd, **kwargs)
    try:
        return proc.wait(timeout=timeout_s), False
    except subprocess.TimeoutExpired:
        print(f"[TIMEOUT] 超过 {timeout_s}s 未退出，杀进程树: {cmd}")
        _kill_process_tree(proc)
        return proc.returncode if proc.returncode is not None else -1, True


# T3（2026-12-12）：smoke 清单提升到模块级，供 --list / --only 复用
smoke_files = [
    # T10（2026-12-17）：链顺序三缓冲/块首一致读取源码契约。
    "smoke_chain_order_atomic.py",
    # H-3（2026-12-18）：空间 late/motion 状态改请求位、RT 块首消费的源码契约。
    "smoke_rt_state_write_contract.py",
    # H1（2026-12-25 复审）：三桥插件槽导出与 stop 销毁互斥（纯源码扫描）。
    "smoke_bridge_plugin_slot_lock_contract.py",
    # H4（2026-12-25 复审）：VAIO/VM stop quarantine 恢复路径（纯源码扫描）。
    "smoke_bridge_stop_quarantine_recovery.py",
    # B11（2026-12-25 复审低项）：原生/工具侧 L10/L11/L13/L15/L16/L19/L20 契约。
    "smoke_review_12_25_low_contract.py",
    # T11（2026-12-17）：整脚本 SKIP=exit 2 与 runner 计数契约。
    "smoke_skip_contract.py",
    "smoke_convolver_spectrum.py",
    "smoke_chain_meter.py",
    "smoke_convolver.py",
    # T2（2026-12-17）：convolver.mix/enable 写侧 jdsp_lock 契约（纯源码）。
    "smoke_convolver_lock_contract.py",
    "smoke_guard_flow.py",
    "smoke_liveprog.py",
    # 2026-10-30：gmem 区从「每 VM 内嵌 64MB」改为按需分配，防止回归
    "smoke_liveprog_gmem.py",
    # P-076..P-079（2026-12-10）：gmem 偏移/跨度、结构体指针与 region 句柄守卫。
    "smoke_liveprog_gmem_guards.py",
    # P-080..P-082（2026-12-10）：资产编译/处理矩阵 + 声道/流/采样率探针。
    "smoke_liveprog_assets_matrix.py",
    # C1：矩阵负/零形状、求解器维度失败与输出尺寸契约；子进程隔离崩溃。
    "smoke_eel_matrix_safety.py",
    # P-074（2026-12-04）：IIRBandSplitter varparm 参数门卫，子进程隔离崩溃回归。
    "smoke_liveprog_iir_guard.py",
    # 五域审查 T3（2026-12-05）：带期望几何的块入口不被外来 pending 改宽，
    # 效果库 HAL 几何钉死所依赖的引擎语义；引擎产物活体 + 内置反向自检。
    "smoke_geometry_pin.py",
    # P-087/P-088（2026-12-13，审查登记 PLT-09）：gmem 区表账目与耗尽可诊断；
    # 真实分配器主机夹具（含反向对照）+ Windows 引擎产物的耗尽测量。
    "smoke_gmem_region_table.py",
    # TLS-149（2026-12-13）：校准换算器每个采样率各自拟合、逐段回读并登记偏差；
    # 含反向对照。
    "smoke_cal2vdc_48k_readback.py",
    "smoke_viz_lowfreq.py",
    "smoke_viz_multichannel.py",
    # Task 19：静音 / 10kHz / 白噪声 / 粉红噪声的原生频谱受控回归。
    "smoke_viz_controlled_signals.py",
    "smoke_latency_probe.py",
    "smoke_latency_components.py",
    "smoke_block1056.py",
    "smoke_plugin_host.py",
    "smoke_plugin_host_process.py",
    "smoke_plugin_host_editor.py",
    # T8（2026-12-17）：扫描/预检使用独立宿主 client 的源码契约。
    "smoke_plugin_scan_host_isolation.py",
    # iZotope Ozone/RX 12 加载契约：setProcessing 返回 kNotImplemented 不得致命，
    # 且 process() 音频必须存活；机器上无 iZotope 插件时自动 SKIP
    "smoke_plugin_izotope_setproc.py",
    # T-01：三大商业插件（Pro-Q 3 / Ozone 12 / Element FX）load→unload
    # 全链路。默认无 GUI（`--gui` 才开编辑器）；本机未安装目标插件时 SKIP。
    "smoke_three_key_plugins.py",
    "smoke_plugin_pdc.py",
    "smoke_aud01_pdc_repro.py",
    "smoke_plugin_bus.py",
    "smoke_plugin_chain.py",
    "smoke_plugin_chain_stages.py",
    "smoke_plugin_channels.py",
    "smoke_plugin_metadata.py",
    "smoke_plugin_arch_detect.py",
    # VST2 64/32 位（2026-11-03）：快扫/深扫/加载/音频/编辑器/预设/拒绝路径。
    "smoke_plugin_vst2.py",
    "smoke_vst2_cancel_contract.py",
    # 同套断言走进程外：x64 沙箱 + x86 位桥 + 重载清环。
    "smoke_plugin_vst2_process.py",
    "smoke_win32_plugin_host.py",
    "smoke_multislot_and_stages.py",
    # E9 跨模式一致性（进程内 vs 进程外逐位比对）。历史：建门禁时对 HEAD
    # 报红抓出 E12 P0（missStreak 自毁）；E12/E13 修复后转绿，现为常驻
    # 回归守卫（slot 健康 + processCalls 推进 + 对齐逐位一致）。
    "smoke_cross_mode_consistency.py",
    # E14 预热直通双发门禁：直通块不得被宿主回放（prime 补位机制守卫）
    "smoke_plugin_prime_no_double_send.py",
    # 链级启用开关（VB 按路插件处理底层）：关=逐位直通+latency 归零，
    # 重启用=延迟线复位后效果恢复，槽位挂载状态全程保留
    "smoke_plugin_chain_enable.py",
    # F-2 真旁路生命周期门禁：旁路=空链同值（链层跳过槽位）、取消旁路
    # 必须恢复激活处理（泵线程生命周期切换 + 在途 process 握手）
    "smoke_plugin_bypass_lifecycle.py",
    # 桥挂载提速门禁（2026-10-23）：eng[0] 同步 + 其余组后台补齐；
    # 掩码外组不加载、掩码新使能组自动补挂。App 占槽时自动让路。
    "smoke_vm_plugin_load_fast.py",
    # F-4 裁定守卫（2026-10-23）：宿主进程 BELOW_NORMAL 不得外溢到 RT
    # 音频线程（实测音频线程仍 15=TIME_CRITICAL，降级只作用于工作线程）。
    "smoke_plugin_host_priority.py",
    # B3 卸载隔离门禁（2026-10-24）：RT 滞留（假实例 process 阻塞）时卸载
    # 必须按墙钟上界返回并保留实例，不得硬清零后照常销毁（use-after-free）。
    "smoke_plugin_quarantine.py",
    "smoke_config_and_matrix.py",
    # ADR-003 Phase B 多声道电平门禁（2026-10-24）：ABI v2 尺寸/版本 +
    # ch=8/6 逐声道异幅电平 + gate 动态行更新 + vendor/GR 作用域语义 +
    # stereo 回归（MC→stereo 切换无残留泄漏）
    "smoke_mc_channel_levels.py",
    # B4 门禁（2026-10-24）：RT 不得改写 vendor 开关（lost update）。
    # 源码不变式 + 调用级门控接线（comp FL/FR mask）+ 60 轮竞态
    # （MC 处理中翻转 tube.enable，结束后 vendor 开关必须为 0）。
    "smoke_rt_vendor_flags.py",
    # F1 门禁（2026-10-24）：插件 DLL 目录通用化 + AddDllDirectory cookie
    # 引用计数回收。不得识别任何厂商名（源码不变式），卸载必须 RemoveDllDirectory
    # 否则进程搜索路径单调增长 → 后续插件解析同名 DLL 绑到私有副本 → ABI 崩溃。
    "smoke_dll_dirs.py",
    # D2 门禁（2026-10-24）：三桥释放前的 Sleep(50) 猜测改 rtInBlock 确定
    # 性排空（含审查漏点 VmBridge.FreeTestFile）。三层：源码不变式 /
    # guard+排空单测 / ASIO 实测 test_stop 不再是固定 50ms。
    "smoke_d2_rt_drain.py",
    "smoke_d3_vaio_pump_wait.py",
    # 监听镜像门禁（ASIO-2 补全，2026-11-14）：VAIO 桥第二路渲染
    # 真接线（config mirror 键 → vaio_start → 泵内分路）+ 喂流规划
    # 守恒/钳制单测。防「开关只落盘无消费端」的装饰实现回潮。
    "smoke_vaio_monitor_gate_contract.py",
    # B1-d 门禁（2026-10-24）：comp 启动段原声直通。旧实现的抽干循环在
    # 管线首块产出前不执行，输出缓冲里仍是未处理输入（调用方 in==out）；
    # 块长不整除 hop 时还会周期性复发。改为显式启动缺额 D（吐静音）+
    # 抽干不足补静音，延迟 = frames + D 且计入上报。
    "smoke_b1d_comp_startup.py",
    # D1 门禁（2026-10-24）：延迟表口径——结构性帧数不再当毫秒常量。
    # D7（同日）修正其换算基准为工作采样率，具体标定值移入 D7 门禁。
    "smoke_d1_latency_sr.py",
    # D7 门禁（2026-10-24）：ASRC taps 单点定义（64/32 分叉已收）+ 延迟口径
    # 按工作采样率域 + comp 剖面随 tf 变（块长口径后来被 B1-d 推翻并重写，
    # 见下）+ limiter 按 lookahead 模式（默认 0ms）+ ASRC 环形缓冲分量 +
    # 上报值==脉冲实测。
    "smoke_d7_asrc_consistency.py",
    # Batch 1 C-01/E-01: isolated low-rate and near-neighbor ASRC safety.
    "smoke_asrc_safety.py",
    # D5 门禁（2026-10-24）：插件槽异步等待上界 150s → 5s + 墙钟收口 +
    # 超时兜底（同步 unload）+ timedOut 上报。数值与链路任一项回退即红。
    "smoke_d5_slot_timeout.py",
    # D4-b 门禁（2026-10-24）：全仓静默异常。四类分治 + 四条规则
    # （R1 空块必留痕/R2 循环包壳必限流/R3 禁匿名 catch/R4 理由
    # 不得敷衍），含规则引擎单测、全仓扫描、接线完整性与反向判红。
    # 平台分类在 PLATFORM_ANY（2026-11-08 自 WINDOWS 集移入：
    # 纯源码扫描，Linux CI 必须实跑）。
    "smoke_d4b_swallow.py",
    "smoke_apo_param_layout.py",
# D-2 assets 门禁的端到端反向验证（2026-12-12）：在临时 git 仓库构造
# .irs/.vdc 违规，钉住「git 提取 → 判红 → 点名」整条链路。门禁原有 A5
# 只验探测器函数，验不到扫描链路退化。
    "smoke_assets_gate_reverse.py",
    # runner 资源锁行为回归（2026-12-12）
    "smoke_runner_lock.py",
    "smoke_apo_plugin_layout.py",
# ASIO 跨进程契约（r61 S5）：参数块 + 遥测块，平台分类在
# PLATFORM_ANY（纯源码扫描，Linux CI 必须实跑）。
    "smoke_asio_driver_params.py",
    "smoke_asio_telemetry_contract.py",
    "smoke_apo_transit_contract.py",
# 跨进程字符串参数承载契约（2026-12-11）：见 PLATFORM_ANY 处的说明。
    "smoke_asio_string_params.py",
    "smoke_vaio_capture_mute_contract.py",
    "smoke_vaio_processed_ring_contract.py",
    "smoke_audit_rulings_contract.py",
# PLG-04（2026-12-12）：隔离编辑器推送失败重试→拒开→notice，纯源码契约。
    "smoke_plugin_iso_push_contract.py",
# r43 门禁（2026-11-17）：ACL 接管合并原 DACL + props clear
# 容忍值不存在（宾机全机无声/附加误判实证）。平台分类在
# PLATFORM_ANY：纯源码扫描，Linux CI 必须实跑。
    "smoke_apo_config_acl_props.py",
    "smoke_round5_forensics.py",
    "smoke_round6_vaio_unmap.py",
    "smoke_vaio_clock_grid.py",
    "smoke_vaio_formats.py",
    "smoke_vaio_capture_lock.py",
    "smoke_vaio_loopback_analyze.py",
    "smoke_win_env_sanitize.py",
    "smoke_ps1_bom.py",
    "smoke_round7_vaio_fmt.py",
    # EEL 手册防漂移门禁（2026-11-08）：手册 92 条 ↔ VM fnTable1
    # 200 函数的存在性与定长签名比对（freembuf 幽灵条目、mldivide /
    # quadprog 等签名个数错误、num_ch 等宿主条目缺失的全量比对收口）。
    "smoke_eel_manual.py",
    # 多声道 EEL 脚本级门禁（2026-11-09，方案 B）：8 声道 spl 读写、
    # 逐声道增益、滑块与立体声隔离、回读/状态、未使能直通。
    "smoke_liveprog_mc.py",
    # 多声道 EEL 边界/竞态门禁（2026-11-09，方案 B）：越界声道、
    # num_ch 切换、坏脚本保旧码、unload、比特精确、非有限卫士、
    # @block 语义、小块长、换码竞态压测。
    "smoke_liveprog_mc_stress.py",
    # 多声道 EEL 范例实测（2026-11-09，方案 B）：增益矩阵/环绕
    # 延迟填充/中置增强/LFE 保护四个可投产脚本逐个加载断言。
    "smoke_liveprog_mc_examples.py",
    # APO 导入多声道脚本实测（2026-12-21，APO-IMP-1 S3）：夹具由 Dart
    # 生成器产出（app/auradsp_app/test/fixtures/apo_multichannel_generated.eel），
    # 断言 8ch/6ch/4ch 各槽相对增益与 APO 语义一致（C → spl2、RL → 8ch spl6
    # / 4ch spl2、6ch 无后环绕）。
    "smoke_apo_multichannel.py",
    # D6 门禁（2026-10-24）：补丁编号单点化。77 处 PATCHED 标记里 45 处不带
    # P-NNN，PATCHES.md 号称唯一真相源却九套编号并存（拿代码里的 B5 去查表
    # 查不到；P2.4 全仓只命中一处 PDF）。P-NNN 成为唯一权威标识，专项代号
    # 降级为别名。含两种真实漏网形态（编号写在说明文字里 / 日期在编号前）的
    # 判红断言——它们按行 grep 都看着"有编号"。
    "smoke_d6_patch_ids.py",
    # P-029/P-030 门禁（2026-10-24）：采样率域一致性 + 两个静默失效。
    # 自研 DSP 链在 ASRC 之外却用工作率算系数 → 96k 下 filter -3dB 漂到
    # 2000Hz、192k 漂到 3986Hz（对照组 vendor EQ 三档恒定）；eq.enable=0
    # 关不掉 vendor EQ（上游 Enable 无 else）；多声道 IR（3/5/6/7/8ch）
    # 曾"加载成功但无卷积"，现须显式拒绝。
    "smoke_sr_rate_alignment.py",
    "smoke_eq_response.py",
    "smoke_liveprog_response.py",
    "smoke_latency_real_resource.py",
    # §7-1 门禁（2026-10-24）：viz 帧的 Python 镜像单源。改造前
    # tools/ 与 test/ 下各有 8 份彼此独立的手抄 ctypes 定义，ABI v1→v2
    # 时漏改其中几份 → 脚本按旧尺寸申请缓冲、引擎按新尺寸写 → 静默堆
    # 越界（审查 A1/A2/A3 三处其实是同一个 bug 的三个副本）。现在镜像
    # 只在 tools/lib/viz_frame.py 定义一次，M1 抓第二份定义、M2 逐字段比
    # 偏移（只比 sizeof 会放行"字段顺序错但总长凑巧相同"）、M3 管版本联动。
    # 含四级反向判红 + 0xCD 哨兵包裹缓冲的越界活体守卫。
    "smoke_g7_1_viz_mirror.py",
    # §7-2 门禁（T-02 登记）：三桥 abi 与引擎 auradsp_abi 同代际 + gcc
    # 合成假引擎验证 ABI 不匹配拒绝 / 匹配放行。
    "smoke_g7_2_bridge_abi.py",
    # §7-5 门禁（2026-10-24）：三座桥的 .def ↔ 头文件 ↔ Dart 绑定。实测
    # 三桥全漂且方向不同：asio/vaio 各漏导出 slot_{set,get}_channels（Dart
    # 硬 lookup，ASIO/VAIO 后端下插件槽构造即抛 ArgumentError 再被上层吞
    # 掉）、vb 的 auto_protect/protect_test 一直在 .def 里导出而头文件没
    # 声明。含活体层：真相源 DLL 必须真的导出 Dart 硬绑定符号（.def 改了
    # 没重新编译，纯清单门禁照样绿——只有这一层能抓到）。
    "smoke_g7_5_bridge_exports.py",
    # E4 门禁（2026-10-24）：viz Stage 16 采样点跨模式同语义。MC 侧原在
    # basspsycho 之后采样、stereo 在之前——同一 "BassMono" 槽两种模式量的
    # 不是同一链位置，切模式该柱跳变（实测 pre-fix MC 虚高 1.47dB）。判红
    # 原理：采样点在 basspsycho 之前 ⇔ bass 开/关两态 stage16 读数逐位相等；
    # 另附输出 RMS 非空转证明与 stereo 回归守卫。
    "smoke_e4_stage16_crossmode.py",
    "smoke_abi_consistency.py",
    # P5 统一桥契约（2026-10-29）：清单门禁之外，查真相源 DLL 是否真导出
    # 14 个 ab_*、ab_abi_version、capabilities 自报、ab_detect 与旧前缀同源，
    # 以及 VM 运行态 ab_start→status(gated/idleMs)→ab_stop。
    "smoke_bridge_unified_abi.py",
    # B-1 调试串门禁：源码零 cout [DBG + Release DLL 无 [DBG（计划 D1 §3.3）
    "smoke_release_strings.py",
    "smoke_apo_engine_binary.py",
    "smoke_apo_engine.py",
    "smoke_apo_plan.py",
    "smoke_apo_doctor.py",
    # M1 平台隔离门禁（2026-10-29）：引擎可移植核心零 OS 头/Win32 符号；
    # 端口头纯声明 + Windows 实现存在 + 扫描器反向自检。
    "smoke_platform_isolation.py",
    # 进度小窗隔离纪律（2026-11-24）：UI 子进程永不带崩宿主脚本。
    "smoke_progress_ui.py",
    # M4 Dart 平台隔离门禁（2026-10-29）：lib/ 业务文件零 Platform.is；
    # PlatformProfile 成员齐全；AudioOut 端口/工厂/WASAPI 实现归位。
    "smoke_dart_platform_quarantine.py",
    # r44 S4 测试页三段化结构门禁（2026-11-17）：WaveSource 取代
    # ToneSource、isolate 传输三命令、setSource 跨源保留路径、
    # 测试页三卡与旧芯片退役，纯源码扫描。
    "smoke_dart_test_wave.py",
    # 2026-11-24 审查 F-1 补登记：以下 8 条自 r47/r49 登记日起只在
    # PLATFORM_ANY 分类里、从未进执行清单（静默假绿），本轮补入；
    # 防复发自检见 smoke_runner_registry.py。
    "smoke_runner_registry.py",
    # Task 12：证书身份与 SSH 主机密钥必须失败关闭；无网络/信任库副作用。
    "smoke_remote_security.py",
    # 本地工具维护：旧快照清理、分块哈希、PS1 解析与应急脚本守卫。
    "smoke_remote_tooling.py",
    # Task 13：停止监听后在途回调失效，退出释放可视化资源。
    "smoke_viz_lifecycle.py",
    "smoke_dart_chcap_authority.py",
    "smoke_apo_engch_truncate.py",
    "smoke_dart_r46_display_list.py",
    "smoke_r47_vb_channel_discipline.py",
    "smoke_module_abandon_contract.py",
    "smoke_r47_vaio_selfheal.py",
    "smoke_r47_input_metering.py",
    "smoke_r49_mc_stage_meters.py",
    "smoke_r49_vb_testfile_channels.py",
    # S2 Linux 源表门禁（2026-11-01，ADR-012 §4.3）：Linux 编译闭包不含
    # jamesdsp.c / Win32 源、gcc shim 与 stdint 前置注入在场、.map 同源。
    # 2026-11-20 重校：闭包从 CMake 派生（插件子系统 2026-11-02 立项后
    # 默认 ON），真实源表 + 可达本地头的守卫感知 Win32 扫描。
    "smoke_linux_source_table.py",
    # Batch 1 B1-T2（2026-12-03）：Android CMake 编译闭包与 16KB/符号契约门禁。
    "smoke_android_source_table.py",
    # 补登（2026-12-04，review finding-5）：捕获独占/Shizuku、资源包、
    # SAF/前台服务组合根三条 Android 契约门禁，纯源码/资源扫描。
    "smoke_android_capture.py",
    # AND-01（2026-12-13）：Root 守护进程对端鉴权 + 入库 dex 新鲜度代理。
    "smoke_android_daemon_peer_auth.py",
    "smoke_android_resource_pack.py",
    "smoke_android_runtime_base.py",
    # AND-48（2026-12-29）：Android 备份白名单契约（Manifest + 两份 XML 规则）。
    "smoke_android_backup_policy.py",
    # M-A5 发版工程化（2026-12-04）：installer/android、CI J9、签名与
    # 平台注册的静态契约，防止打包套件回退成空头。
    "smoke_android_installer_contract.py",
    # 五域审查 P0（2026-12-05）：效果库 HAL 契约门禁（tag 路由 / 数据面
    # 容量与分块 / 几何钉死），静态契约 + 主机夹具，不依赖 NDK/adb。
    "smoke_android_hal_contract.py",
    # 五域审查 P0（2026-12-05）：AuradspEngine 包装层主机行为夹具（真实
    # 源码 + 真实引擎产物），几何钉死 / reset 重钉 / 重开不自锁。
    "smoke_android_hal_engine_host.py",
    # 五域审查 T5（2026-12-05）：AidlEffectBase 锁模型主机并发夹具（真实
    # registrar 源码 + 垫片 AIDL/fmq），控制面不被数据面挡住 / RESET 与
    # process 互斥 / close 不死锁；含反向对照与 Linux 上的 ThreadSanitizer。
    "smoke_android_hal_lock_model.py",
    # 五域审查 T9（2026-12-05）：Android JNI 泵几何钉死主机夹具（真实泵
    # 源码 + 真实引擎产物），pending 不被激活 / 非 2 声道直通；含反向对照。
    "smoke_android_jni_geometry.py",
    # ADR-012 §4.3 补件（2026-11-20）：Linux 音频模式三 id 由 composeMode
    # 产出且不落 Windows id、设置页按 OS 门控不出现 Windows 专有选项；
    # Linux 插件能力现行边界（2026-11-02 立项后 D-7 隐藏已解除，改钉
    # 「能力把关不硬编码平台」+「不导出自身 LV2/CLAP」）。纯源码扫描。
    "smoke_audio_modes_linux.py",
    "smoke_linux_plugin_ui.py",
    # S1 Linux 引擎功能门禁（2026-11-01）：.so 信号链真实跑通（EQ tap
    # 非零，与 verify_dll_copies 同口径）；产物经 engine_artifact 解析，
    # 缺失时自 SKIP。Windows 上该产物不存在 → 自 SKIP 不误红。
    "smoke_linux_engine_process.py",
    # 测试补强轮（2026-11-01）：Linux 三门禁（PLATFORM_LINUX，非 Linux
    # 主机由 runner 自动 SKIP）——.so 导出集 == .def 恒等、PulseAudio
    # 输出通路契约、发布 bundle 布局；外加两条跨平台工具门禁：
    # sync_artifacts 干跑语义、CI 工作流骨架。
    "smoke_linux_engine_exports.py",
    "smoke_linux_pulse_output.py",
    "smoke_linux_bundle_layout.py",
    # S5a：virtual 模式平台机制（null-sink + monitor 采集链路）。
    "smoke_linux_virtual_sink.py",
    # S5a 真机补强（2026-11-02）：driver 模式 snd-aloop 回环采集链路；
    # 模块未加载或无回环设备时自 SKIP。
    "smoke_linux_driver_loopback.py",
    # 二期 A3（2026-11-02）：ALSA 专家模式——源码不变量 + libasound
    # 对 null 设备的活体契约（协商/writei/readi/delay/缺设备错误面）。
    "smoke_linux_alsa_backend.py",
    # 二期插件阶段四（2026-11-02）：插件宿主——posix 平台层/App 接线
    # 源码不变量 + 现场编译 CLAP 资产经 C ABI 全链活体断言。
    "smoke_linux_plugin_host.py",
    # Part I Q1（2026-11-10）：逐槽故障闩锁（加载闩锁/恢复闭环/
    # 隔离宿主崩溃外墙）。
    "smoke_plugin_fault_latch.py",
    "smoke_projectm_bridge_runtime_linux.py",
    "smoke_sync_artifacts_tool.py",
    "smoke_ci_workflow.py",
    # 子进程输出解码口径（2026-12-11）：文本模式 subprocess 必须显式
    # 给 encoding=/errors=，否则中文 Windows 上按 GBK 解码 UTF-8 会抛
    # UnicodeDecodeError 并把子进程输出丢掉（假红）。两平台可跑。
    "smoke_subprocess_encoding.py",
    # RT 状态纪律（2026-12-11，R-03 销项）：参数钩子不得直写 RT 线程每块
    # 读改写的状态；autogain 复位走「控制线程发请求、RT 消费」。两平台可跑。
    "smoke_rt_state_discipline.py",
    # S5b：XDG 配置/数据目录拆分守护（XDG 变量、HOME 回退、迁移清单）。
    "smoke_xdg_paths.py",
    "smoke_ir_block_jitter.py",
    "smoke_eq_viz_tap.py",
    "smoke_mc_viz_taps.py",
    "smoke_pcm_tap.py",
    "smoke_projectm_bridge_runtime.py",
    "smoke_bassmono.py",
    "smoke_haas.py",
    "smoke_spatial.py",
    "smoke_spatial_binaural.py",
    "smoke_exciter.py",
    "smoke_exciter_even.py",
    "smoke_fx_gain.py",
# 默认 2ch 链平直不变量（业主裁定 2026-12-11，ADR-015）：全部效果关闭
# （含限幅器开关）、无插件/脚本时链必须平直。私有引擎实例实测，不走
# 共享参数块。Windows 运行期实测（需引擎 DLL），平台分类 PLATFORM_WINDOWS。
    "smoke_default_chain_flat.py",
    "smoke_arbmag.py",
    "smoke_arbmag_freqpoints.py",
    "smoke_iir_shadow_contract.py",
    "smoke_shadow_publish_contract.py",
    "smoke_vb_replace_backfill.py",
    "smoke_vb_geometry_convergence.py",
    "smoke_vb_viz_merge_gate.py",
    "smoke_vaio_retry_cancel.py",
    "smoke_capture_auto_channels.py",
    "smoke_dll_search_order.py",
    "smoke_oversample_latency.py",
    "smoke_psycho_mc.py",
    "smoke_factory_presets.py",
    "smoke_reverb_rate_consistency.py",
    "smoke_comp_workblock_depth.py",
    "smoke_mc_comp_gr.py",
    "smoke_post_trim_scope.py",
    "smoke_string_readback.py",
    "smoke_gate_deesser.py",
    "smoke_deesser.py",
    "smoke_front_state_reset.py",
    "smoke_dyneq.py",
    "smoke_mp3.py",
    "smoke_vm_detect.py",
    "smoke_vm_pump.py",
    "smoke_vb_bridge_contract.py",
    # ENG-03 阶段2（2026-12-22）：流边界桥/驱动接线契约，平台分类在
    # PLATFORM_ANY（纯源码扫描，Linux CI 必须实跑）。
    "smoke_stream_boundary_bridge_contract.py",
    "smoke_vm_bridge.py",
    # Z12 超预算自动保护门禁（2026-10-23）：注入观测值 → 收窄到热组 →
    # 回落自动恢复；手动改掩码立即取消；关保护不进入。App 占槽时让路。
    "smoke_vm_protect.py",
    # Z17 组间并行处理门禁（2026-10-24）：串/并行双路位级对账 + 语义断言
    # + 遥测相等 + 墙钟（8 组 × 250µs 假插件：并行 <60% 串行）。不依赖 VM 在线。
    "smoke_vm_parallel.py",
    "smoke_apo_inspect.py",
    "smoke_apo_register.py",
    "smoke_apo_selftest.py",
# ASIO 宿主（Phase 1）：枚举对账注册表 + 双驱动发声；无 ASIO 驱动时自动 SKIP
    "smoke_asio_probe.py",
    "smoke_asio_tone.py",
# ASIO 自研驱动（Driver 线 Phase 1）：COM In-Proc Server 握手 + 能力协商 + MMCSS 双缓冲泵
    "smoke_asio_driver.py",
# Task 16：真实 remap ABI + channel_map 宿主夹具；引擎 DLL 依赖使其 Windows 专属。
    "smoke_asio_driver_channel_map.py",
# ASIO 常驻桥（Phase 2）：VM 虚拟 ASIO 上 10s，bypass 开/关峰值差 +
# vizGrp/peak 断言 + slot 被占优雅让路（-3 语义同 05）
    "smoke_asio_bridge.py",
# ASIO 多声道传输（B2c）：asio_start_ex(Nch) + 引擎 channels.count 对齐 +
# 6ch 文件注入/bypass + 驱动能力降级；无 in/out>=6 驱动时自动 SKIP
    "smoke_asio_multichannel.py",
# ASIO 桥跨线程重开回归（r57 P0）：主线程 start/stop 后从新线程再启——
# IASIO 的 STA 套间约束；修复前二启必失败，无驱动/被占时自动让路
    "smoke_asio_restart_threads.py",
# AuraVAIO 虚拟声卡桥（Mode 1）：探测端点与无驱动防御 / 有驱动回环断言
    "smoke_vaio_bridge.py",
# AuraVAIO 声道模式协商契约（2026-11-05）：auto/manual 切换下有效档位
# 回读、非法值拒绝与 auto 下写 count 不改变有效档位。
    "smoke_vaio_channel_mode.py",
    "smoke_channel_map.py",
    "smoke_crossfeed.py",
    "smoke_basspsycho.py",
    "smoke_filter.py",
    "smoke_loudness.py",
    "smoke_tube.py",
    "smoke_stereo.py",
    "smoke_shelf.py",
    "smoke_input.py",
    "smoke_bass.py",
    "smoke_comp.py",
# E-01 门禁：comp 频点交叉/等值/全 20000Hz 时输出有限 + 参数回读不变；
# 子进程日志层断言 pchip 不再刷 "Abscissas..." 报警。
    "smoke_comp_band_order.py",
# Z13 compander 控制线程/RT 竞争门禁（2026-10-23）：双 UI 线程高频拖
# comp.gain*/结构参数 + RT 连续 process。修复前实测访问违例（生产崩溃
# 同根：FFTCompanderInit 重置 count/指针表与 RT 消耗循环无互斥）。
    "smoke_comp_race.py",
# Z14 DDC 控制线程/RT 竞争门禁（2026-10-23）：高频 ddc.enable +
# 交替 ddc.load 两份大 VDC + RT 连续 process。修复前 enable 落入
# DDCStringParser 解析瞬窗即误拒；修复后控制侧同锁零误拒。
    "smoke_ddc_race.py",
# DDC 解析/文件门回归（2026-11-20 审查 V-02/V-03/V-04）：畸形 DDC
# （nan/inf、越节、个数不等、非 5 倍数）必须被拒；DDC 上限服从
# gate.maxFileMb；重采样跳节错位由内嵌 C 直测锁定（无编译器 SKIP）。
    "smoke_ddc_parser_guard.py",
# B1 liveprog 影子 VM 编译门禁（2026-10-24）：RT 连续 process 逐块
# 计时 + UI 线程高频加载重脚本（~26ms 编译）/坏脚本/变增益脚本。
# 修复前（持 jdsp_lock 原地编译）RT 每窗口被挡 ~26ms、总产出仅 ~400
# 块、最大块 ~50ms；修复后产出 ~74k 块、最大块 <1ms、编译窗口内
# 每窗口 ~300 块，且停流连发加载经 eelInFlight==0 守卫全部成功。
    "smoke_liveprog_race.py",
    "smoke_limiter.py",
    "smoke_lookahead_limiter.py",
# ADR-010 门禁（2026-10-31 D-1 裁定）：限幅器是链尾最后一道门——
# 总输出增益 / 逐声道 trim 必须排在限幅器之前。四条路径（立体声 / 矩阵 /
# 双耳 / 离散多声道）各跑「限幅开 → 峰值 ≤ 门限」与「限幅关 → 峰值显著
# 超门限」两组对照，后者是反向验证：post gain 若被挪到限幅器之后，
# 前者必红而后者仍绿 → 门禁非空转。此前该不变量只写在注释里，无人执行。
    "smoke_limiter_final_gate.py",
# P-047 逐声道卷积池 / 主卷积 / 拓扑重置的并发门禁（L-01 / L-02 / L-03）：
# 控制线程高频改 EQ/arbmag 曲线与开关（触发池重载）+ 切 channels.mode/
# count/spatial（触发 reset_channel_state），RT 线程连续 process。
# 修复前为单池实现：控制线程 LoadImpulseResponse 释放池内卷积器内存与 RT
# 的 Process 竞争 ⇒ UAF（访问违例 / 输出被野指针污染）。
    "smoke_pool_race.py",
    "smoke_dynamic_gr_and_gate.py",
    "smoke_multichannel_discrete.py",
# B 轮补充：全参数扫描（159 有界参数 roundtrip/clamp/NaN/默认回读）+ 多声道掩码
# （8 按声道效果器 mask=0 不变式 + arbmag/comp/eq 立体声实现语义登记）
    "smoke_effects_allparams.py",
# 调试体系门禁（2026-11-01）：禁止业务代码直接 print/debugPrint；
# DebugTrace/HUD/命令行启动器必须存在。平台分类在 PLATFORM_ANY
# （2026-11-08 自 WINDOWS 集移入，理由同 D4-b）。
    "smoke_debug_policy.py",
    "smoke_oversample_aliasing.py",
    "smoke_reverb.py",
# WP0 脚手架（多声道重构与混响边界 2026-10-25）：新参数默认/往返/越界拒绝、
# reverb.engine 只读与路径映射、stereo 逐位不变。后续 WP 的 smoke 骨架
# 一并登记（当前打印 SKIP 退出 0，实现后转真断言）。
    "smoke_wp0_scaffold.py",
    "smoke_reverb_boundary.py",
    "smoke_mc_reverb.py",
    "smoke_reverb_native_params.py",
    "smoke_spatial_fdn_removed.py",
    "smoke_mc_comp_persch.py",
    "smoke_mc_comp_rate.py",
    "smoke_stream_boundary.py",
    "smoke_mc_comp_dual_table.py",
    "smoke_mc_comp_binaural_rate.py",
    "smoke_bass_mode_resend.py",
    "smoke_apo_mode_retry.py",
    "smoke_apo_loadengine_clear.py",
    "smoke_dis3_throttle.py",
    "smoke_ins4_package_signature_gate.py",
    "smoke_ins1_resume_fail_closed.py",
    "smoke_lsp4_resource_fail_closed.py",
    "smoke_lsp3_plugin_standalone.py",
    "smoke_lsp125_plugin_licenses.py",
    "smoke_lsp68_plugin_platform.py",
    "smoke_asio_stop_contract.py",
    "smoke_freeverb_width_contract.py",
    "smoke_freeverb_width_widen.py",
    "smoke_mc_chain_consistency.py",
    "smoke_mc_eq_persch.py",
    "smoke_bassmono_pairs.py",
    "smoke_postgain_persch.py",
    "smoke_channel_switch_reset.py",
# X-6 修复（2026-10-26）：dyneq/exciter no-LFE 默认掩码随 channels.count
# 按布局平移（4ch 0x0F / 6ch 0x37）+ 自定义掩码保留 + 4ch BR 音频级断言。
    "smoke_channel_mask_default_follow.py",
    "smoke_spatial_style_custom.py",
    "smoke_eq_freq_clamp.py",
    "smoke_vb_8x8_budget.py",
# P2/P3 静音门控（2026-10-29）：引擎 gated 快路径（hold 2s + 残量
# -120dB 双条件、同块退出、viz 照常发射、开效果器后 gated 耗时
# <25%）+ 桥层状态机单测（silence_gate_test.exe，三桥共用头）。
    "smoke_silence_gate.py",
    "smoke_graph_order.py",
    "smoke_ddc.py",
    "test_editor_topology.py",
    "probe_component.py",
    "test_cross_system_verify.py",
    # T14：与插件无关的引擎守卫常驻；插件夹具缺失不影响它。
    "smoke_engine_guards.py",
    # C2：扫描基准（无插件环境自动 SKIP，故可值守）
    "bench_scan_c2.py",
    # C3：异步挂载/卸载（无插件环境自动 SKIP，故可值守）
    "bench_load_async_c3.py",
    # C4：编辑器容器与子窗口尺寸一致 + 拉伸跟随（无插件环境自动 SKIP）
    "test_editor_size_c4.py",
    # 2026-12-07 登记补齐：以下文件已在 PLATFORM_ANY 且两平台可跑，
    # 但从未进入执行清单（与 r47/r49 同类静默假绿）。registry 门禁
    # 要求磁盘、平台集、执行清单三者对齐，缺一即红。
    "smoke_dist_manifest_recursive.py",
    "smoke_dist_manifest_archive.py",
    "smoke_android_deploy_hygiene.py",
    "smoke_plugin_bitness_truth.py",
    "smoke_plugin_platform_truth.py",
    "smoke_plugin_arm64_host.py",
    "smoke_ui_trace_contract.py",
    "smoke_ui_perf_report.py",
    "smoke_plugin_probe_api.py",
    # tools/ 与 test/ 顶层结构契约（2026-12-12）：防止散落文件回潮
    "smoke_layout_contract.py",
    # T15：UI 隔离/所有权源码契约（跨平台源码扫描）。
    "smoke_ui_isolation_contract.py",
    # finding-8 回归：帧统计纯函数契约（跨平台，不依赖 projectM/GPU）。
    "smoke_milkdrop_frame_stats_contract.py",
    # 三产品线版本一致性（2026-12-12）：versionCode 可计算、模块版本跟随 App、模块 ID 不可变
    "smoke_version_lines.py",
    # MilkDrop 预设运行时实证（2026-12-14）：每个预设用全新实例
    # 加载并等过渡结束，确认真的出画面（不是黑帧）
    "smoke_milkdrop_render.py",
]


def run_smoke_tests(only=None, timeout_s=None, strict_env_skip=False):
    """跑 smoke 清单。

    T14（2026-12-17，测试门禁复审 finding-1）：结果语义分层——
      * 0 = 本脚本主契约断言全部执行并通过；
      * 2 = 整脚本未执行主契约（缺产物/缺环境），计 SKIPPED，绝不冒充 PASS；
      * 其它非零/崩溃/超时 = FAIL。
    strict_env_skip=True 时把 rc=2 的「整脚本跳过」判为 FAIL（用于要求
    产物必须实跑的发布门禁）；平台不支持造成的跳过不受 strict 影响。
    """
    print("========================================")
    print("  Running AuraDSP Engine Smoke Tests   ")
    print("========================================")
    # T3：只有筛选时才建局部副本——直接给 `smoke_files` 赋值会让它成为
    # 局部名，然后 `sf for sf in smoke_files` 自我引用报 UnboundLocalError。
    selected = smoke_files
    if only is not None:
        selected = [sf for sf in smoke_files if sf in only]
    if not selected:
        # T14：显式选择为空时不得打印 ALL PASSED / 返回 0（空跑不是全绿）。
        print("  NO SMOKE TESTS SELECTED")
        print("========================================")
        return 1
    all_pass = True
    passed = skipped = failed = 0
    skipped_platform_files = []
    skipped_env_files = []
    ui = _progress_ui("AuraDSP Smoke Tests", total=len(selected))
    cancelled_run = False
    for sf in selected:
        if ui and ui.cancelled():
            print("\n[CANCEL] 进度窗取消：跳过剩余 smoke")
            all_pass = False
            cancelled_run = True
            break
        path = os.path.join(SMOKE_DIR, sf)
        if not os.path.exists(path):
            # TST1-01：清单条目缺失（拼写错误/删除/重命名）必须判
            # FAIL——此前只 WARN 并 continue，汇总仍可 ALL PASSED。
            print(f"[FAIL] File not found: {sf}（执行清单条目缺失）")
            failed += 1
            all_pass = False
            if ui:
                ui.advance()
                ui.log(f"[FAIL] {sf} not found")
            continue
        req = required_platform(sf)
        if not platform_supported(req):
            print(f"[SKIP] {sf} (requires {req}, current {CURRENT_PLATFORM})")
            skipped += 1
            skipped_platform_files.append(sf)
            if ui:
                ui.advance()
                ui.log(f"[SKIP] {sf}")
            continue
        print(f"\n---> Running {sf}...")
        if ui:
            ui.step(sf)
        # 墙钟敏感的用例需独占 CPU：全量跑时邻居负载会让它们偶发红，
        # 单独跑却必过，最容易被误判成回归（见 EXCLUSIVE_SMOKES 注释）。
        smoke_timeout = _resolve_timeout("AURADSP_SMOKE_TIMEOUT_S", 1800,
                                         timeout_s)
        if sf in EXCLUSIVE_SMOKES:
            _log = (lambda m: (print(m), ui.log(m)) if ui else print(m))
            with exclusive_resource(sf, log=_log):
                rc, timed_out = _run_timed(
                    [sys.executable, path], smoke_timeout)
        else:
            rc, timed_out = _run_timed(
                [sys.executable, path], smoke_timeout)
        if timed_out:
            print(f"[FAIL] {sf} " + ("timeout" if timed_out
                                     else f"returned code {rc}"))
            failed += 1
            all_pass = False
            if ui:
                ui.advance()
                ui.log(f"[FAIL] {sf} (rc={rc})")
        elif rc == 2:
            # T11（2026-12-17，owner 裁定 B）：整脚本跳过 = exit 2。
            # T14：strict 模式下「整脚本未执行」= FAIL，不是 SKIPPED。
            if strict_env_skip:
                print(f"[FAIL] {sf} (rc=2, strict: 整脚本跳过按未执行判失败)")
                failed += 1
                all_pass = False
                if ui:
                    ui.advance()
                    ui.log(f"[FAIL] {sf} (rc=2, strict)")
            else:
                print(f"[SKIP] {sf} (rc=2)")
                skipped += 1
                skipped_env_files.append(sf)
                if ui:
                    ui.advance()
                    ui.log(f"[SKIP] {sf} (rc=2)")
        elif rc != 0:
            print(f"[FAIL] {sf} returned code {rc}")
            failed += 1
            all_pass = False
            if ui:
                ui.advance()
                ui.log(f"[FAIL] {sf} (rc={rc})")
        else:
            print(f"[PASS] {sf}")
            passed += 1
            if ui:
                ui.advance()
                ui.log(f"[PASS] {sf}")
    print("\n========================================")
    all_skipped = failed == 0 and passed == 0 and skipped > 0
    if all_skipped:
        print("  ALL SMOKE TESTS SKIPPED              ")
    elif failed == 0 and passed > 0 and skipped > 0:
        # T14：PASS+SKIP 混合绝不写 [100%]——跳过项没有被验证。
        print("  ALL SMOKE TESTS PASSED WITH SKIPS    ")
        print(f"    PASS {passed} | SKIP {skipped}（其中平台 {len(skipped_platform_files)}"
              f" / 环境 {len(skipped_env_files)}）")
    elif failed == 0 and passed > 0:
        print("  ALL SMOKE TESTS PASSED [100%]        ")
    else:
        print("  SOME SMOKE TESTS FAILED!             ")
    print(f"  PASS {passed} | SKIP {skipped} | FAIL {failed}   ")
    if skipped_platform_files:
        print("  SKIPPED (platform): "
              + ", ".join(skipped_platform_files))
    if skipped_env_files:
        print("  SKIPPED (env): " + ", ".join(skipped_env_files))
    print("========================================")
    run_ok = (failed == 0 and not cancelled_run and passed > 0)
    if ui:
        ui.done(run_ok,
                "用户取消" if cancelled_run else
                f"PASS {passed} | SKIP {skipped} | FAIL {failed}")
    if cancelled_run:
        return 1
    if failed == 0 and passed == 0 and skipped > 0:
        return 2
    if failed > 0 or passed == 0:
        return 1
    return 0


def run_ui_tests(target=None, timeout_s=None):
    print("========================================")
    print("  Running AuraDSP UI Automation Tests  ")
    print("========================================")
    # target 先解析校验：非 Windows 整体跳过时也不吞掉拼写错误。
    target_path = None
    if target:
        target_path = os.path.join(UI_DIR, target if target.endswith(".py") else f"{target}.py")
        if not os.path.exists(target_path):
            print(f"[ERROR] UI test not found: {target_path}")
            return 1
    # M5：UI 自动化全部依赖 Windows 窗口栈与 ui_test_kit，非 Windows 统一跳过。
    if not platform_supported("windows"):
        print(f"  ALL UI TESTS SKIPPED (requires windows, current {CURRENT_PLATFORM})")
        print("========================================")
        return 0
    if target_path:
        targets = [target_path]
    else:
        targets = [
            # TST1-05: ui_assert was unregistered; it asserts on committed
            # screenshots and now exits nonzero on failure.
            os.path.join(UI_DIR, "ui_assert.py"),
            os.path.join(UI_DIR, "ui_verify_slider_reset.py"),
            os.path.join(UI_DIR, "ui_verify_preset_and_memory.py"),
            os.path.join(UI_DIR, "ui_verify_plugins.py"),
            os.path.join(UI_DIR, "ui_verify_vst_and_eel.py"),
            os.path.join(UI_DIR, "ui_verify_advanced_sections.py"),
            # T15（2026-12-17 复审 finding-3）：chain_meter / effects_3d 仍是
            # 未迁移的裸 Win32 脚本（按映像名全局杀进程、复用用户已有窗口，
            # 且坐标以最大化窗口为基准）。在按新 kit 重新标定前从默认
            # --ui 清单移除；两脚本自身也加了 AURADSP_UI_ALLOW_LEGACY 守卫。
        ]
    all_pass = True
    # T15：本轮所有 UI 子进程共享一个隔离运行根（APPDATA/LOCALAPPDATA/
    # TEMP/TMP 全量重定向），子进程环境显式传入；结束后统一清理。
    if sys.path and UI_DIR not in sys.path:
        sys.path.insert(0, UI_DIR)
    try:
        import ui_test_kit
    except Exception as e:  # noqa: BLE001
        print(f"[FAIL] 无法导入 ui_test_kit: {e}")
        return 1
    run_env = ui_test_kit.child_env()
    run_root = ui_test_kit.run_root()
    try:
        for tp in targets:
            name = os.path.basename(tp)
            print(f"\n---> Running UI verification: {name} "
                  "(isolated profile)...")
            rc, timed_out = _run_timed(
                [sys.executable, tp],
                _resolve_timeout("AURADSP_UI_TIMEOUT_S", 1800, timeout_s),
                env=run_env)
            if timed_out or rc != 0:
                print(f"[FAIL] {name} " + ("timeout" if timed_out
                                            else f"failed with code {rc}"))
                all_pass = False
            else:
                print(f"[PASS] {name}")
    finally:
        ui_test_kit.cleanup_run_root(run_root)
    return 0 if all_pass else 1


def run_perf_regression(scenario="all", mode="sysapo", strict=False,
                        timeout_s=None):
    """Windows 性能回归：调用 installer/build/windows/perf_regression.py。

    不属于 --smoke 常驻门禁：会移动鼠标、最小化窗口，必须有前台桌面会话。
    产物默认落在 <repo>/.tmp/perf-regression/<时间戳>/（已 gitignore）。
    """
    print("========================================")
    print("  AuraDSP Windows Perf Regression     ")
    print("========================================")
    if not platform_supported("windows"):
        print(f"  SKIPPED (requires windows, current {CURRENT_PLATFORM})")
        print("========================================")
        return 0
    # tools 重构（a1199b56，2026-12-12）曾把根级散落文件归位到
    # tools/build/windows/；2026-12-24 实现再迁入 installer/build/windows/，
    # 旧路径保留薄壳，此处直接指向实现。
    tool = os.path.join(ROOT_DIR, "installer", "build", "windows", "perf_regression.py")
    if not os.path.exists(tool):
        print(f"[ERROR] 性能回归入口缺失: {tool}")
        return 1
    exe = os.path.join(ROOT_DIR, "app", "auradsp_app", "build", "windows",
                       "x64", "runner", "Release", "auradsp_app.exe")
    if not os.path.exists(exe):
        print("[ERROR] 缺少 release 产物，先执行：")
        print("        flutter build windows --release --no-tree-shake-icons")
        return 1
    outdir = os.path.join(ROOT_DIR, ".tmp", "perf-regression",
                          datetime.now().strftime("%Y%m%d-%H%M%S"))
    cmd = [sys.executable, tool, "--mode", mode, "--scenario", scenario,
           "--outdir", outdir]
    if strict:
        cmd.append("--strict")
    print(f"[perf] mode={mode} scenario={scenario} strict={strict}")
    rc, timed_out = _run_timed(
        cmd, _resolve_timeout("AURADSP_PERF_TIMEOUT_S", 3600, timeout_s))
    if timed_out:
        print("[FAIL] perf 回归超时，已杀进程树")
        return 1
    return rc


def main():
    parser = argparse.ArgumentParser(description="AuraDSP Test Runner")
    parser.add_argument("--smoke", action="store_true", help="Run C++ engine smoke tests")
    parser.add_argument("--android", action="store_true",
                        help="Run Android static contract gates (host-only, no device)")
    parser.add_argument("--ui", nargs="?", const="all", help="Run UI automation tests (or specify test name)")
    parser.add_argument("--perf", nargs="?", const="all",
                        choices=["all", "startup", "viz", "play", "minimized"],
                        help="Run Windows perf regression (or specify one scenario)")
    parser.add_argument("--perf-mode", default="sysapo",
                        choices=["sysapo", "voicemeeter_api"],
                        help="Perf regression audio mode (default: sysapo)")
    parser.add_argument("--perf-strict", action="store_true",
                        help="Perf regression exits non-zero when thresholds are exceeded")
    parser.add_argument("--timeout", type=float, default=None,
                        help="单文件超时秒数（覆盖各类别默认与环境变量；"
                             "<=0 关闭，仅人工调试）")
    parser.add_argument("--strict-env-skip", action="store_true",
                        help="把 rc=2 的整脚本跳过判为失败（要求产物必须实跑"
                              "的发布门禁用；平台不支持造成的跳过不受影响）")
    parser.add_argument("--no-progress-ui", action="store_true",
                        help="不打开进度小窗（默认打开；等效 AURADSP_NO_UI=1）")
    # T3（2026-12-12 test 整理）：多平台与定向执行
    parser.add_argument("--list", action="store_true",
                        help="列出 smoke 清单与平台归属后退出（不执行）")
    parser.add_argument("--only", default=None, metavar="PATTERN",
                        help="只跑名字包含 PATTERN 的 smoke（逗号分隔多个）")
    parser.add_argument("--platform", default=None,
                        choices=["windows", "linux", "macos", "other", "auto"],
                        help="覆盖平台判定（auto=按本机）；可在 Windows 上"
                             "预览 Linux 清单，或显式跑跨平台用例")
    args = parser.parse_args()
    if args.no_progress_ui:
        os.environ["AURADSP_NO_UI"] = "1"
    strict_env_skip = bool(args.strict_env_skip
                           or os.environ.get("AURADSP_SMOKE_STRICT") == "1")

    # 平台覆盖必须先于任何 platform_supported() 调用生效
    global CURRENT_PLATFORM
    if args.platform and args.platform != "auto":
        CURRENT_PLATFORM = args.platform

    if args.list:
        return list_smoke_tests()

    if args.perf:
        return run_perf_regression(args.perf, args.perf_mode, args.perf_strict,
                                   timeout_s=args.timeout)
    if args.android:
        return run_smoke_tests(only=ANDROID_SMOKES, timeout_s=args.timeout,
                               strict_env_skip=strict_env_skip)
    if args.ui:
        target = None if args.ui == "all" else args.ui
        return run_ui_tests(target, timeout_s=args.timeout)
    else:
        only = None
        if args.only:
            pats = [p.strip() for p in args.only.split(",") if p.strip()]
            only = [f for f in smoke_files if any(p in f for p in pats)]
            if not only:
                print(f"[ERROR] --only {args.only!r} 没匹配到任何 smoke")
                return 1
        return run_smoke_tests(only=only, timeout_s=args.timeout,
                               strict_env_skip=strict_env_skip)


if __name__ == "__main__":
    sys.exit(main())
