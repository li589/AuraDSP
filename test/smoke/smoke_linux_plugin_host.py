# -*- coding: utf-8 -*-
"""smoke_linux_plugin_host — Linux 插件宿主门禁（二期阶段四，2026-11-02）。

两半：
  1. 源码不变量（无条件执行）：platform/posix 对应物在位、Linux
     CMake 插件默认 ON 且编入 posix 源、编辑器槽方法已归位
     manager 本体、App 侧 LinuxPluginHost 接线与 supportsPlugins
     放开、插件页扫描目录区不再被 Linux 隐藏。
  2. 活体全链（需已构建的插件版引擎 + C 编译器）：现场编译门禁
     资产 probe_gain.c（CLAP，固定增益 0.5）为 .clap，经引擎
     C ABI（现行签名：create(采样率, 块长)、slot_load(path, id)）
     完成 create→scan→get_all 元数据断言→slot_load→status
     hasActive→set_bypass→process 峰值断言（0.8×0.5=0.4）→
     unload→destroy。引擎旁有 plugin_host_x64 时追加 remote 半：
     AURA_PLUGIN_HOST_MODE=process 下同链重跑，断言 status 的
     remoteMode=true、宿主进程在位、经共享内存环的 process 峰值
     同为 0.4。引擎产物缺失时活体半自 SKIP（CI 的 J3 会下载
     J2 产物实跑；本地先构建引擎即可）。

注意：若引擎是 OFF（stub）构建，scan 返回 0 —— 活体半据此
FAIL 并提示构建口味不对（J2 默认产物为 ON 构建）。

[editor] 节（E4，2026-11-04）：三格式 GUI 探针经引擎真链开
编辑器，独立 X 见证工具（x11_tree_check.c）在 X 树上核验容器
与插件子窗口；无 DISPLAY 时自启 Xvfb，都没有则整节 SKIP。
"""
import atexit
import ctypes
import json
import os
import shutil
import subprocess
import sys
import time
import tempfile

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TEST_DIR)
APP = os.path.join(ROOT, "app", "auradsp_app")
ENGINE = os.path.join(ROOT, "engine")

sys.path.insert(0, TEST_DIR)
import engine_artifact  # noqa: E402

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def own_host_pids(name):
    """本进程的直接子进程中名为 name 的宿主 pid 列表。

    旧口径 pgrep 数全系统同名进程：残留/并行/泄漏的宿主都算本链
    在位，生命周期回归假绿。引擎在本进程内，隔离宿主必为本进程
    直接子进程，故按 ppid 过滤（读 /proc，不依赖 pgrep）。"""
    pids = []
    try:
        entries = os.listdir("/proc")
    except OSError:
        return pids
    for entry in entries:
        if not entry.isdigit():
            continue
        try:
            with open(os.path.join("/proc", entry, "stat"),
                      encoding="utf-8", errors="replace") as f:
                stat = f.read()
            # comm 在括号内且可含空格/括号：从最后一个 ) 后解析
            rparen = stat.rfind(")")
            comm = stat[stat.find("(") + 1:rparen]
            fields = stat[rparen + 2:].split()
            ppid = int(fields[1])  # state 之后即 ppid
            if ppid != os.getpid():
                continue
            if comm == name:
                pids.append(int(entry))
                continue
            exe = os.readlink(os.path.join("/proc", entry, "exe"))
            if os.path.basename(exe) == name:
                pids.append(int(entry))
        except (OSError, ValueError, IndexError):
            continue
    return pids


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def source_invariants():
    posix = os.path.join(ENGINE, "plugins", "platform", "posix")
    for name in ("win32_util.h", "win32_compat.h", "module_pump.h",
                 "plugin_util_posix.cpp"):
        check(os.path.isfile(os.path.join(posix, name)),
              f"platform/posix/{name} 在位")
    cmake = read(os.path.join(ROOT, "core", "desktop", "linux",
                              "CMakeLists.txt"))
    check('option(AURADSP_ENABLE_PLUGINS "Build VST3/CLAP plugin '
          'hosting subsystem" ON)' in cmake,
          "Linux CMake 插件默认 ON")
    check("platform/posix/plugin_util_posix.cpp" in cmake,
          "Linux CMake 编入 posix 平台源")
    check("AURADSP_HOST_INPROC=1" in cmake, "进程内宿主标记在位")

    mgr = read(os.path.join(ENGINE, "plugins", "driver",
                            "plugin_host_manager.cpp"))
    gui = read(os.path.join(ENGINE, "plugins", "platform", "win32",
                            "plugin_gui_win32.cpp"))
    for m in ("showEditorSlot", "closeEditorSlot", "isEditorOpenSlot"):
        check(f"PluginHostManager::{m}" in mgr, f"{m} 已归位 manager")
        check(f"PluginHostManager::{m}" not in gui,
              f"{m} 不再留在 win32 GUI 文件")

    # 安全审查（2026-11-02）：IPC 对端认证与边界钳制不变量。
    host_dir = os.path.join(posix, "host")
    hm = read(os.path.join(host_dir, "plugin_host_main_posix.cpp"))
    hc = read(os.path.join(host_dir, "plugin_host_client_posix.cpp"))
    sr = read(os.path.join(host_dir, "plugin_shared_region_posix.cpp"))
    check("SO_PEERCRED" in hm and "cred.uid" in hm,
          "[sec] 宿主 accept 后校验对端 uid")
    check("chmod(options.pipeName" in hm and "0600" in hm,
          "[sec] 宿主 socket 文件 chmod 0600")
    check("SO_PEERCRED" in hc and "cred.uid" in hc,
          "[sec] 客户端 connect 后校验宿主 uid")
    check("unpackTransportChannels(in.reserved)," in hm
          and "kChannels)" in hm,
          "[sec] 宿主音频线程声道数钳制到 kChannels")
    check("fstat" in sr and "st_size" in sr,
          "[sec] SharedRegion::open 映射前校验对象尺寸")
    check("S_ISDIR" in hc and "::stat(xdg" in hc,
          "[sec] socketBaseDir 校验 XDG 目录存在性（死目录回落 /tmp）")
    check("O_CREAT | O_EXCL" in hm and "cred.pid == options.parentPid" in hm,
          "[sec] PLG-34 宿主信号量 O_EXCL 且只接受父进程连接")
    check("mkdtemp" in hc and "0700" in hc and "cred.pid != m_process" in hc,
          "[sec] PLG-34 客户端私有 socket 目录与宿主 pid 校验")
    check("m_ownsName" in sr and "shm_unlink" in sr,
          "[sec] PLG-14 SharedRegion 仅创建者摘名")
    check('dir + "/../"' not in hc,
          "[sec] PLG-15 宿主 exe 定位不含 .. 父目录候选")

    profile = read(os.path.join(APP, "lib", "platform",
                                "platform_profile.dart"))
    check("Platform.isWindows || Platform.isLinux" in profile,
          "supportsPlugins 已放开 Linux")
    adapters = read(os.path.join(APP, "lib", "platform", "adapters.dart"))
    check("LinuxPluginHost" in adapters, "adapters 分派 LinuxPluginHost")
    host = read(os.path.join(APP, "lib", "platform", "port",
                             "plugin_host.dart"))
    check("linuxInProcess" in host and "canEdit: false" in host,
          "linuxInProcess 能力集在位（无显示时 canEdit 如实 false）")
    # 编辑器阶段（2026-11-04）：X11 窗口层 + canEdit 能力探测。
    check("linuxInProcessWithEditor" in host and "canEdit: true" in host,
          "[editor] linuxInProcessWithEditor 能力集在位（canEdit true）")
    linux_host = read(os.path.join(APP, "lib", "platform", "plugins",
                                   "plugin_host_linux.dart"))
    check("DISPLAY" in linux_host and "linuxInProcessWithEditor" in linux_host,
          "[editor] LinuxPluginHost 按 DISPLAY 探测编辑器能力")
    check(os.path.isfile(os.path.join(posix, "plugin_gui_x11.cpp")),
          "[editor] platform/posix/plugin_gui_x11.cpp 在位")
    check("plugin_gui_x11.cpp" in cmake,
          "[editor] Linux CMake 编入 X11 窗口层")
    gui_x11 = read(os.path.join(posix, "plugin_gui_x11.cpp"))
    check("libX11.so.6" in gui_x11 and "guiX11Dispatch" in gui_x11,
          "[editor] X11 层运行时 dlopen + 分发入口在位")
    # 编辑器代码审查（2026-11-04）：鲁棒性不变量。
    check("XSetErrorHandler" in gui_x11 and "onXError" in gui_x11,
          "[editor][sec] 非致命 X 错误处理器在位（防 BadWindow 杀进程）")
    check("budget" in gui_x11 and "XPendingFn" in gui_x11,
          "[editor] 分发事件循环有单轮上限（防洪流饿死泵任务）")
    # 全项目审查 PLG-01（2026-11-05）：VST3 预置整读必须有尺寸上限，
    # 且 tellg 失败（负值）必须被拒（旧实现强转 size_t 成天文数字）。
    vst3 = read(os.path.join(ENGINE, "plugins", "formats", "vst3",
                             "vst3_instance.cpp"))
    check("kMaxPresetBytes" in vst3 and "endPos < 0" in vst3,
          "[preset] VST3 loadPreset 有尺寸上限且拒绝负 tellg")
    page = read(os.path.join(APP, "lib", "features", "plugins_page.dart"))
    check("if (!PlatformProfile.isLinux)" not in page,
          "插件页扫描目录区不再对 Linux 隐藏")

    # 双宿主路由不变量（阶段五）
    scanner_cpp = read(os.path.join(ENGINE, "plugins", "driver",
                                    "plugin_scanner.cpp"))
    check("remoteClientFor" in scanner_cpp and
          "pluginBinaryBitness" in scanner_cpp and
          "HostArch::X86" in scanner_cpp,
          "manager 双宿主分派在位（位数探测 + x86 客户端）")
    client_posix = read(os.path.join(ENGINE, "plugins", "platform",
                                     "posix", "host",
                                     "plugin_host_client_posix.cpp"))
    check('"/plugin_host_x86"' in client_posix and
          '"/plugin_host_x64"' in client_posix,
          "POSIX 客户端按位数定位双宿主")
    check("AURADSP_BUILD_HOST_X86" in cmake and
          "plugin_host_x86" in cmake,
          "Linux CMake 含 x86 桥宿主目标（multilib 开关）")
    check("formats/vst2/vst2_driver.cpp" in cmake and
          "formats/vst2/vst2_instance.cpp" in cmake and
          "formats/vst2/vst2_metadata.cpp" in cmake,
          "Linux CMake 编入 VST2 驱动三源")
    registry = read("engine/plugins/driver/plugin_driver_registry.cpp")
    check("defined(__linux__)" in registry and
          "createVst2FormatDriver" in registry,
          "注册表对 Linux 注册 VST2 驱动")
    util_posix = read(os.path.join(
        ENGINE, "plugins", "platform", "posix", "plugin_util_posix.cpp"))
    check("peHasVst2Entry" in util_posix and "DT_GNU_HASH" in util_posix,
          "POSIX peHasVst2Entry 解析 ELF 动态符号（含 GNU 哈希路线）")
    check("static_cast<int64_t>(fsize)" in util_posix,
          "peHasVst2Entry 文件上界走 int64_t（32 位进程 long 溢出防线）")


def process_peak(lib, H, src, dst, expect=0.4, deadline_s=2.0):
    """反复喂块直到输出峰值收敛到期望值，或截止时间到。

    远程路径是流水线语义（E15）：处理结果在后续回调才回到输出，
    宿主音频线程在繁忙的 CI runner 上可能晚于固定窗口苏醒——
    原固定 6 次 x 10ms 窗口曾在 CI 上等不到首个回块、误报直通
    值 0.8（run 41449998675 J3；同源码本机不复现）。改为轮询
    至收敛（上限 2s）：真故障仍会以截止时的峰值如实失败。
    进程内路径同步生效，首轮即收敛。"""
    peak = 0.0
    end = time.monotonic() + deadline_s
    while True:
        lib.auradsp_process(H, src, dst, 1024)
        peak = max(abs(dst[i]) for i in range(2048))
        if abs(peak - expect) < 1e-3 or time.monotonic() >= end:
            return peak
        time.sleep(0.01)


def run_chain(lib, plug_dir, mode):
    """一条完整的 C ABI 插件链（现行签名）。mode: inproc/remote。
    remote 模式下音频经共享内存环传输，结果按 E15 流水语义在
    后续回调到达，故连跑数次取末次峰值；inproc 首调即断言。
    早退路径一律 destroy（finally），不泄漏宿主喂后续断言。"""
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    h = lib.auradsp_create(48000.0, 4096)
    check(bool(h), f"[{mode}] auradsp_create(48000, 4096) 成功")
    if not h:
        return
    H = ctypes.c_void_p(h)
    try:
        _run_chain_body(lib, plug_dir, mode, H)
    finally:
        lib.auradsp_destroy(H)


def _run_chain_body(lib, plug_dir, mode, H):
    # 注意：auradsp_plugin_scan 是三参（h, dirs, deep_scan）。ctypes 不设
    # argtypes 时少传一参，deep_scan 读到的是寄存器残留值——本机曾因此
    # 在 remote 半拿到快扫元数据（寄存器残留恰为 0），CI 上残留恰为非 0
    # 而长期假绿（2026-12-09 FULLGATE-1 盘点定罪）。必须显式传 1：
    # 本链断言的是工厂真值（name/vendor），快扫值不算数。
    n = lib.auradsp_plugin_scan(H, plug_dir.encode(), 1)
    check(n >= 1, f"[{mode}] scan 找到门禁插件（n={n}；为 0 说明引擎是 "
                  "stub 构建，口味不对）")
    if n < 1:
        return
    buf = ctypes.create_string_buffer(262144)
    rc = lib.auradsp_plugin_get_all(H, buf, 262144)
    items = json.loads(buf.value.decode()) if rc >= 1 else []
    check(len(items) >= 1, f"[{mode}] get_all 返回至少一条")
    if not items:
        return
    it = items[0]
    check(it.get("name") == "Probe Gain" and it.get("format") == "CLAP",
          f"[{mode}] 元数据 name/format 正确"
          f"（{it.get('name')}/{it.get('format')}）")
    check(it.get("vendor") == "AuraDSP Probe",
          f"[{mode}] 元数据 vendor 经工厂信息得到（{it.get('vendor')}）")
    rc = lib.auradsp_plugin_slot_load(
        H, 0, it["path"].encode(), it["id"].encode())
    check(rc == 1, f"[{mode}] slot_load(path, id) 成功（rc={rc}）")
    if rc != 1:
        return
    sbuf = ctypes.create_string_buffer(65536)
    lib.auradsp_plugin_slot_get_status(H, 0, sbuf, 65536)
    st = json.loads(sbuf.value.decode())
    check(st.get("hasActive") is True, f"[{mode}] status hasActive=true")
    if mode == "remote":
        check(st.get("remoteMode") is True,
              "[remote] status remoteMode=true（确实走了隔离宿主）")
        hosts = own_host_pids("plugin_host_x64")
        check(len(hosts) >= 1,
              f"[remote] 本进程子进程 plugin_host_x64 在位（pids={hosts}）")
    rc = lib.auradsp_plugin_slot_set_bypass(H, 0, 0)
    check(rc == 1, f"[{mode}] set_bypass(0) 成功（rc={rc}）")
    src = (ctypes.c_float * 2048)()
    dst = (ctypes.c_float * 2048)()
    for i in range(2048):
        src[i] = 0.8
    peak = process_peak(lib, H, src, dst)
    check(abs(peak - 0.4) < 1e-3,
          f"[{mode}] process 峰值 {peak:.4f} == 0.8×0.5（插件真实生效）")
    rc = lib.auradsp_plugin_slot_unload(H, 0)
    check(rc == 1, f"[{mode}] slot_unload 成功（rc={rc}）")



def run_bundle_scan(lib, tmp, cc):
    """VST3 bundle 的 Linux 布局解析（2026-11-03，32 位对等）：
    plugin_bundle.cpp 此前只有 Windows 架构目录，Linux 下目录型
    VST3 扫描不可见。用 CLAP 探针二进制拼 Contents/<arch>-linux
    布局做扫描级断言——验的是 bundle 发现/解析/位数判定/偏好序，
    不是 VST3 格式本身（内层是 CLAP 二进制，64 位条目走快速元
    数据兜底、不会真加载）。32 位半需 multilib 编探针，缺失即
    SKIP 该半。"""
    def build(args, out):
        r = subprocess.run(
            [cc, *args, "-shared", "-fPIC", "-O2",
             "-I", os.path.join(ROOT, "vendor", "plugin-api"),
             os.path.join(TEST_DIR, "smoke", "probe_gain.c"), "-o", out],
            capture_output=True, text=True, errors="replace", timeout=600)
        return r.returncode == 0

    bdir = os.path.join(tmp, "bundles")
    p64 = os.path.join(tmp, "probe64.so")
    if not build([], p64):
        print("  SKIP bundle 节：64 位探针编译失败")
        return
    def bundle(name, arch, src):
        d = os.path.join(bdir, name + ".vst3", "Contents", arch)
        os.makedirs(d)
        shutil.copy(src, os.path.join(d, name + ".so"))

    bundle("BundleA", "x86_64-linux", p64)
    bundle("BundleC", "x86_64-linux", p64)
    p32 = os.path.join(tmp, "probe32.so")
    have32 = build(["-m32"], p32)
    if have32:
        bundle("BundleB", "x86-linux", p32)
        bundle("BundleC", "x86-linux", p32)
    else:
        print("  SKIP bundle 32 位半：-m32 编译不可用（缺 multilib）")

    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    h = lib.auradsp_create(48000.0, 4096)
    check(bool(h), "[bundle] auradsp_create 成功")
    if not h:
        return
    H = ctypes.c_void_p(h)
    # 同 run_chain 的注释：必须显式传第三参。本节断言的是 bundle 发现与
    # 文件头位数（按 stem 名索引），口径是快扫，显式传 0。
    n = lib.auradsp_plugin_scan(H, bdir.encode(), 0)
    buf = ctypes.create_string_buffer(262144)
    rc = lib.auradsp_plugin_get_all(H, buf, 262144)
    items = json.loads(buf.value.decode()) if rc >= 1 else []
    by_name = {it.get("name"): it for it in items}
    a = by_name.get("BundleA")
    check(a is not None and a.get("format") == "VST3"
          and a.get("is64Bit") is True,
          f"[bundle] x86_64-linux bundle 可见且判 64 位（n={n}）")
    c = by_name.get("BundleC")
    check(c is not None and c.get("is64Bit") is True,
          "[bundle] 双架构 bundle 优先取 64 位二进制")
    if have32:
        b = by_name.get("BundleB")
        # 契约（2026-11-04 扫描归属重构起）：32 位条目的兼容性按位桥
        # 可用性判定——位桥在位 isCompatible=true 且无错误文案；缺失
        # 则 false 且文案指明缺 plugin_host_x86。旧口径「一律不兼容 +
        # 请安装 64 位版本」已退役，不得再现。
        err = (b.get("errorMessage") or "") if b else ""
        compat_ok = b is not None and (
            (b.get("isCompatible") is True and err == "")
            or (b.get("isCompatible") is False
                and "plugin_host_x86" in err))
        check(b is not None and b.get("is64Bit") is False and compat_ok
              and "请安装 64 位版本" not in err,
              "[bundle] 仅 x86-linux 的 bundle 可发现且兼容性随位桥可用性")
    lib.auradsp_destroy(H)



def _tree_names(witness, env):
    try:
        r = subprocess.run([witness], capture_output=True, text=True, errors="replace",
                           timeout=10, env=env)
        if r.returncode != 0:
            return None
        return r.stdout.splitlines()
    except (OSError, subprocess.SubprocessError):
        return None


def _wait_names(witness, env, want, timeout=4.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        names = _tree_names(witness, env)
        if names is not None and want in names:
            return True
        time.sleep(0.15)
    return False


def _tree_wins(witness, env):
    """结构化见证行 -> [(id, parent, name)]（TST1-58）。"""
    lines = _tree_names(witness, env)
    if lines is None:
        return None
    wins = []
    for line in lines:
        if not line.startswith("#win id="):
            continue
        head, sep, name = line.partition(" name=")
        if not sep:
            continue
        fields = dict(kv.split("=", 1) for kv in head.split()[1:]
                      if "=" in kv)
        try:
            wins.append((int(fields["id"]), int(fields["parent"]), name))
        except (KeyError, ValueError):
            continue
    return wins


def _wait_child_in_container(witness, env, container, child, timeout=4.0):
    """子窗口须真实挂在本轮容器窗口的父链下：残留同名窗口
    （上轮未关/别的进程）只凭名字不能冒充（TST1-58）。"""
    deadline = time.time() + timeout
    while time.time() < deadline:
        wins = _tree_wins(witness, env)
        if wins:
            parents = {wid: parent for wid, parent, _ in wins}
            containers = {wid for wid, _, name in wins if name == container}
            for wid, parent, name in wins:
                if name != child:
                    continue
                seen = set()
                cur = parent
                while cur and cur not in seen:
                    if cur in containers:
                        return True
                    seen.add(cur)
                    cur = parents.get(cur, 0)
        time.sleep(0.15)
    return False


def run_editor_chain(lib, tmp, cc, cxx):
    """[editor] 编辑器真链（E4）：三格式 GUI 探针经引擎真实通路
    （scan→load→show_editor）打开编辑器，以独立 X 见证工具断言
    容器窗口（show_editor 标题）与插件子窗口（探针固定名）真实
    出现在 X 树上；关闭后子窗口消失。远程模式再验 CLAP 一例
    （窗口在宿主进程内）。无 X 显示且无 Xvfb 可自启时整节 SKIP。
    探针/见证均免 libx11-dev（x11_min.h 自带 ABI 声明，
    -l:libX11.so.6 直指运行时 SONAME）。"""
    env = dict(os.environ)
    xvfb = None
    if not env.get("DISPLAY"):
        xvfb_bin = shutil.which("Xvfb")
        if not xvfb_bin:
            print("  SKIP [editor] 节：无 DISPLAY 且无 Xvfb 可自启")
            return
        for disp in (":97", ":98", ":99"):
            cand = subprocess.Popen(
                [xvfb_bin, disp, "-screen", "0", "1280x800x24"],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(1.0)
            if cand.poll() is None:
                xvfb = cand
                env["DISPLAY"] = disp
                break
            cand = None
        if xvfb is None:
            print("  SKIP [editor] 节：Xvfb 自启失败")
            return
    os.environ["DISPLAY"] = env["DISPLAY"]
    try:
        edir = os.path.join(tmp, "editor_plugins")
        os.makedirs(edir)
        builds = [
            ([cc, "-shared", "-fPIC", "-O2", "-I",
              os.path.join(ROOT, "vendor", "plugin-api"), "-I", TEST_DIR,
              os.path.join(TEST_DIR, "smoke", "probe_clap_gui.c"),
              "-o", os.path.join(edir, "ProbeClapGui.clap"),
              "-l:libX11.so.6"], "CLAP 探针"),
            ([cxx, "-std=c++17", "-shared", "-fPIC", "-O2", "-I",
              os.path.join(ROOT, "vendor", "plugin-api"), "-I", TEST_DIR,
              os.path.join(TEST_DIR, "smoke", "probe_vst3_gui.cpp"),
              "-o", os.path.join(edir, "ProbeVst3Gui.vst3"),
              "-l:libX11.so.6"], "VST3 探针"),
            ([cxx, "-std=c++17", "-shared", "-fPIC", "-O2", "-D__cdecl=",
              "-I", os.path.join(ROOT, "vendor", "plugin-api"),
              "-I", TEST_DIR,
              os.path.join(TEST_DIR, "smoke", "probe_vst2_gui.cpp"),
              "-o", os.path.join(edir, "ProbeVst2Gui.so"),
              "-l:libX11.so.6"], "VST2 探针"),
        ]
        for cmd, what in builds:
            r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", timeout=600)
            if r.returncode != 0:
                print(f"  SKIP [editor] 节：{what}编译失败"
                      f"（{r.stderr.strip()[:120]}）")
                return
        witness = os.path.join(tmp, "x11_tree_check")
        r = subprocess.run(
            [cc, "-O2", "-I", TEST_DIR,
             os.path.join(TEST_DIR, "smoke", "x11_tree_check.c"),
             "-o", witness, "-l:libX11.so.6"],
            capture_output=True, text=True, errors="replace", timeout=600)
        if r.returncode != 0 or _tree_names(witness, env) is None:
            print("  SKIP [editor] 节：见证工具不可用或显示不可达")
            return

        lib.auradsp_create.restype = ctypes.c_void_p
        lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
        for fname in ("auradsp_plugin_slot_show_editor",
                      "auradsp_plugin_slot_close_editor",
                      "auradsp_plugin_slot_is_editor_open"):
            f = getattr(lib, fname)
            f.restype = ctypes.c_int
        lib.auradsp_plugin_slot_show_editor.argtypes = [
            ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p]
        lib.auradsp_plugin_slot_close_editor.argtypes = [
            ctypes.c_void_p, ctypes.c_int]
        lib.auradsp_plugin_slot_is_editor_open.argtypes = [
            ctypes.c_void_p, ctypes.c_int]

        def one_case(tag, plug_dir, title, child_name):
            h = lib.auradsp_create(48000.0, 4096)
            if not h:
                check(False, f"[editor] {tag} auradsp_create")
                return
            H = ctypes.c_void_p(h)
            try:
                lib.auradsp_plugin_scan(H, plug_dir.encode(), 1)
                buf = ctypes.create_string_buffer(262144)
                lib.auradsp_plugin_get_all(H, buf, 262144)
                entries = json.loads(buf.value.decode())
                if not entries:
                    check(False, f"[editor] {tag} 扫描无条目")
                    return
                e = entries[0]
                rc = lib.auradsp_plugin_slot_load(
                    H, 0, e["path"].encode(),
                    (e.get("id") or "").encode())
                check(rc == 1, f"[editor] {tag} slot_load（rc={rc}）")
                if rc != 1:
                    return
                rc = lib.auradsp_plugin_slot_show_editor(
                    H, 0, title.encode())
                check(rc == 1, f"[editor] {tag} show_editor（rc={rc}）")
                if rc != 1:
                    return
                ok = _wait_names(witness, env, title)
                check(ok, f"[editor] {tag} 容器窗口 in X tree")
                ok = _wait_child_in_container(witness, env, title,
                                              child_name)
                check(ok, f"[editor] {tag} 插件子窗口 in X tree"
                          "（父链挂本轮容器）")
                check(lib.auradsp_plugin_slot_is_editor_open(H, 0) == 1,
                      f"[editor] {tag} is_editor_open=1")
                lib.auradsp_plugin_slot_close_editor(H, 0)
                deadline = time.time() + 4.0
                gone = False
                while time.time() < deadline:
                    names = _tree_names(witness, env)
                    if names is not None and child_name not in names:
                        gone = True
                        break
                    time.sleep(0.15)
                check(gone, f"[editor] {tag} 关闭后子窗口消失")
                check(lib.auradsp_plugin_slot_is_editor_open(H, 0) == 0,
                      f"[editor] {tag} is_editor_open=0")
            finally:
                lib.auradsp_destroy(H)

        cases = [
            ("clap", "ProbeClapGui.clap", "GateEditorCLAP",
             "ProbeCLAPEditorChild"),
            ("vst3", "ProbeVst3Gui.vst3", "GateEditorVST3",
             "ProbeVST3EditorChild"),
            ("vst2", "ProbeVst2Gui.so", "GateEditorVST2",
             "ProbeVST2EditorChild"),
        ]
        saved_mode = os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
        try:
            for tag, fname, title, child in cases:
                d1 = os.path.join(tmp, f"ed_{tag}")
                os.makedirs(d1)
                shutil.copy(os.path.join(edir, fname), d1)
                one_case(tag, d1, title, child)
            # 远程（隔离宿主）CLAP 一例：窗口开在宿主进程内。
            os.environ["AURA_PLUGIN_HOST_MODE"] = "process"
            d2 = os.path.join(tmp, "ed_clap_remote")
            os.makedirs(d2)
            shutil.copy(os.path.join(edir, "ProbeClapGui.clap"), d2)
            one_case("clap-remote", d2, "GateEditorCLAPRemote",
                     "ProbeCLAPEditorChild")
        finally:
            os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
            if saved_mode is not None:
                os.environ["AURA_PLUGIN_HOST_MODE"] = saved_mode
    finally:
        if xvfb is not None:
            xvfb.terminate()

def run_vst2_chain(lib, lib_path, tmp, cc, cxx):
    """VST2 活体节（2026-11-04，VST2 的 Linux 跟进验收）：
    探针复用 dev 侧 fixture test/fixtures/vst2_gain/gain_vst2.cpp
    （与 Windows smoke_plugin_vst2 同一标的；编译需 -D__cdecl=
    消解净室头的 MSVC 习语）。文件名与插件真名错开，使快扫 stem
    与深扫真名可区分：
    - 诱饵 .so（无 VSTPluginMain）不得入列（ELF 导出判定把关）
    - 快扫：name=stem、id 空
    - 深扫（默认宿主分派）：64 位得 dispatcher 真值
      （AuraTestVST2 / AuraDSP / 41757261）
    - 深扫（AURA_PLUGIN_DEEP_SCAN=inproc）：VST2 安全政策禁止
      引擎进程内深扫，必须回退快扫值
    - 加载（默认进程内）后峰值 0.8×0.5——探针的 process_float
      内置宿主回调 ABI 绊线（厂商串往返 + 版本 2400），峰值
      成立同时证明 POSIX 宿主回调签名正确
    - 32 位：IA32 可执行时（CI）深扫经 x86 宿主得真值；不可
      执行时（本 VM）回落浅层且兼容性随位桥在位
    - 32 位桥加载（文末子节）：进程模式下经 x86 宿主 slot_load
      + 环传输出声；IA32 不可执行平台 SKIP（CI/真机执行）"""
    vdir = os.path.join(tmp, "vst2chain")
    os.makedirs(vdir)
    fixture = os.path.join(ROOT, "test", "fixtures", "vst2_gain",
                           "gain_vst2.cpp")
    inc = os.path.join(ROOT, "vendor", "plugin-api")

    def build_vst2(args, out):
        r = subprocess.run([cxx, *args, "-shared", "-fPIC", "-O2",
                            "-std=c++17", "-D__cdecl=", "-I", inc,
                            fixture, "-o", out],
                           capture_output=True, text=True, errors="replace", timeout=600)
        return r.returncode == 0 and os.path.isfile(out)

    p64 = os.path.join(vdir, "Vst2Gain64.so")
    if not build_vst2([], p64):
        print("  SKIP VST2 活体节：64 位探针编译失败")
        return
    r = subprocess.run([cc, "-shared", "-fPIC", "-O2", "-I", inc,
                        os.path.join(TEST_DIR, "smoke", "probe_gain.c"),
                        "-o", os.path.join(vdir, "libdecoy.so")],
                       capture_output=True, text=True, errors="replace", timeout=600)
    check(r.returncode == 0, "[vst2] 诱饵 .so 编译成功")
    p32 = os.path.join(vdir, "Vst2Gain32.so")
    have32 = build_vst2(["-m32"], p32)
    if not have32:
        print("  SKIP VST2 32 位半：-m32 编译不可用（缺 multilib）")
    ia32_exec = False
    if have32:
        hello = os.path.join(tmp, "hello32_vst2")
        r = subprocess.run([cc, "-m32", "-xc", "-", "-o", hello],
                           input="int main(){return 42;}",
                           capture_output=True, text=True, errors="replace", timeout=600)
        if r.returncode == 0:
            try:
                ia32_exec = subprocess.run(
                    [hello], capture_output=True, timeout=600).returncode == 42
            except OSError:
                ia32_exec = False

    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]

    def scan(deep):
        h = lib.auradsp_create(48000.0, 4096)
        if not h:
            return {}
        H = ctypes.c_void_p(h)
        lib.auradsp_plugin_scan(H, vdir.encode(), deep)
        buf = ctypes.create_string_buffer(262144)
        rc = lib.auradsp_plugin_get_all(H, buf, 262144)
        items = json.loads(buf.value.decode()) if rc >= 1 else []
        lib.auradsp_destroy(H)
        return {os.path.basename(it.get("path", "")): it for it in items}

    def truth(it):
        return (it is not None and it.get("name") == "AuraTestVST2"
                and it.get("vendor") == "AuraDSP"
                and it.get("id") == "41757261"
                and it.get("format") == "VST2")

    saved = os.environ.get("AURA_PLUGIN_DEEP_SCAN")
    try:
        os.environ.pop("AURA_PLUGIN_DEEP_SCAN", None)
        m = scan(0)
        check("libdecoy.so" not in m,
              "[vst2] 无 VSTPluginMain 的 .so 被 ELF 导出判定过滤")
        q = m.get("Vst2Gain64.so")
        check(q is not None and q.get("name") == "Vst2Gain64"
              and q.get("id") == "" and q.get("format") == "VST2",
              "[vst2] 快扫为文件头值（name=stem、id 空）")
        m = scan(1)
        check(truth(m.get("Vst2Gain64.so")),
              "[vst2] 深扫 64 位（宿主分派）得 dispatcher 真值")
        if have32:
            d32 = m.get("Vst2Gain32.so")
            if ia32_exec:
                check(truth(d32),
                      "[vst2] 深扫 32 位经 x86 宿主得 dispatcher 真值")
            else:
                check(d32 is not None and d32.get("name") == "Vst2Gain32"
                      and d32.get("is64Bit") is False
                      and d32.get("isCompatible") is True,
                      "[vst2] 深扫 32 位（IA32 不可执行）回落浅层且随位桥兼容")
        os.environ["AURA_PLUGIN_DEEP_SCAN"] = "inproc"
        m = scan(1)
        q = m.get("Vst2Gain64.so")
        check(q is not None and q.get("name") == "Vst2Gain64"
              and q.get("id") == "",
              "[vst2] 深扫 inproc 按安全政策回退快扫值（进程内不深扫 VST2）")
    finally:
        if saved is None:
            os.environ.pop("AURA_PLUGIN_DEEP_SCAN", None)
        else:
            os.environ["AURA_PLUGIN_DEEP_SCAN"] = saved

    # 加载 + 出声（默认模式：64 位进程内直挂）
    h = lib.auradsp_create(48000.0, 4096)
    check(bool(h), "[vst2] auradsp_create 成功")
    if not h:
        return
    H = ctypes.c_void_p(h)
    lib.auradsp_plugin_scan(H, vdir.encode(), 1)
    buf = ctypes.create_string_buffer(262144)
    lib.auradsp_plugin_get_all(H, buf, 262144)
    items = json.loads(buf.value.decode())
    it = next((x for x in items
               if x.get("format") == "VST2" and x.get("is64Bit")), None)
    check(it is not None, "[vst2] 深扫结果含 64 位 VST2 条目")
    if it is None:
        lib.auradsp_destroy(H)
        return
    rc = lib.auradsp_plugin_slot_load(
        H, 0, it["path"].encode(), it["id"].encode())
    check(rc == 1, f"[vst2] slot_load 成功（rc={rc}）")
    if rc != 1:
        lib.auradsp_destroy(H)
        return
    sbuf = ctypes.create_string_buffer(65536)
    lib.auradsp_plugin_slot_get_status(H, 0, sbuf, 65536)
    st = json.loads(sbuf.value.decode())
    check(st.get("hasActive") is True, "[vst2] status hasActive=true")
    lib.auradsp_plugin_slot_set_bypass(H, 0, 0)
    src = (ctypes.c_float * 2048)()
    dst = (ctypes.c_float * 2048)()
    for i in range(2048):
        src[i] = 0.8
    peak = process_peak(lib, H, src, dst)
    check(abs(peak - 0.4) < 1e-3,
          f"[vst2] process 峰值 {peak:.4f} == 0.8×0.5"
          "（含宿主回调 ABI 绊线通过）")
    # 预设节（2026-11-08 审计补覆盖）：身份对账 + .fxp 规范布局 +
    # 截断拒绝。此前三格式均无负向预设用例。
    lib.auradsp_plugin_slot_save_preset.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_save_preset.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p]
    lib.auradsp_plugin_slot_load_preset.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_load_preset.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p]
    import struct
    pdir = os.path.join(vdir, "presets")
    os.makedirs(pdir)
    aur2 = os.path.join(pdir, "gain.aurapreset")
    rc = lib.auradsp_plugin_slot_save_preset(H, 0, aur2.encode())
    check(rc == 1 and os.path.getsize(aur2) > 20,
          f"[vst2] save_preset 成功且 AUR2 文件成形（rc={rc}）")
    raw = open(aur2, "rb").read()
    magic, _ver, _kind, uid, psz = struct.unpack_from("<4sIIII", raw, 0)
    check(magic == b"AUR2" and uid == 0x41757261
          and 20 + psz <= len(raw),
          f"[vst2] AUR2 头真值（magic={magic}, uid={uid:#x}, psz={psz}）")
    # 身份不符：改 uniqueId 后必须被拒（A 插件预设不装 B 插件）。
    bad = bytearray(raw)
    struct.pack_into("<I", bad, 12, 0xDEADBEEF)
    badp = os.path.join(pdir, "baduid.aurapreset")
    open(badp, "wb").write(bad)
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, badp.encode())
    check(rc == 0, f"[vst2] uniqueId 不符的 AUR2 预设被拒（rc={rc}）")
    # payloadSize 谎报（截断形）：必须被拒。
    tr = bytearray(raw)
    struct.pack_into("<I", tr, 16, psz + 100)
    trp = os.path.join(pdir, "trunc.aurapreset")
    open(trp, "wb").write(tr)
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, trp.encode())
    check(rc == 0, f"[vst2] payloadSize 谎报的预设被拒（rc={rc}）")
    # 标准 .fxp（vstfxstore.h 规范大端布局，PLG-07）：'FPCh' 才是
    # opaque chunk 形态（chunkSize@56 + chunk@60），'FxCk' 是参数
    # 形态（numParams@24、prgName[28] 后大端 float 数组@56）。
    # chunk=gain 0.25，加载后回存应带出 0.25；fxID 不符必须被拒。
    chunk = struct.pack("<f", 0.25)

    def make_fxp(fxid):
        return (b"CcnK" + struct.pack(">I", 52 + len(chunk)) + b"FPCh"
                + struct.pack(">IIII", 1, fxid, 1, 1)
                + b"AuraTestVST2".ljust(28, b"\0")
                + struct.pack(">I", len(chunk)) + chunk)

    fxp = os.path.join(pdir, "gain.fxp")
    open(fxp, "wb").write(make_fxp(0x41757261))
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, fxp.encode())
    check(rc == 1, f"[vst2] 标准 .fxp(FPCh chunk) 按规范布局加载（rc={rc}）")
    # chunk 生效的旁证：探针 process 增益写死 0.5（ABI 绊线设计），
    # 改以回存校验——加载 fxp 后再 save，参数形态应带出 gain=0.25，
    # 证明 setChunk 真的改了插件状态而非仅返回成功。
    back = os.path.join(pdir, "back.aurapreset")
    rc = lib.auradsp_plugin_slot_save_preset(H, 0, back.encode())
    raw2 = open(back, "rb").read()
    _m2, _v2, kind2, _u2, psz2 = struct.unpack_from("<4sIIII", raw2, 0)
    gain_back = None
    if kind2 == 1 and psz2 >= 8:  # params 形态：count + float[]
        if struct.unpack_from("<I", raw2, 20)[0] >= 1:
            gain_back = struct.unpack_from("<f", raw2, 24)[0]
    check(rc == 1 and gain_back is not None
          and abs(gain_back - 0.25) < 1e-6,
          f"[vst2] .fxp chunk 生效：回存 gain={gain_back} == 0.25")
    fxbad = os.path.join(pdir, "badid.fxp")
    open(fxbad, "wb").write(make_fxp(0xDEADBEEF))
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, fxbad.encode())
    check(rc == 0, f"[vst2] fxID 不符的 .fxp 被拒（rc={rc}）")
    # 'FxCk' 参数形态：numParams@24=1，参数大端 float@56 = 0.75。
    fxparams = (b"CcnK" + struct.pack(">I", 52) + b"FxCk"
                + struct.pack(">IIII", 1, 0x41757261, 1, 1)
                + b"AuraTestVST2".ljust(28, b"\0")
                + struct.pack(">f", 0.75))
    fxp2 = os.path.join(pdir, "gain_params.fxp")
    open(fxp2, "wb").write(fxparams)
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, fxp2.encode())
    check(rc == 1, f"[vst2] 标准 .fxp(FxCk 参数) 按规范布局加载（rc={rc}）")
    back2 = os.path.join(pdir, "back2.aurapreset")
    rc = lib.auradsp_plugin_slot_save_preset(H, 0, back2.encode())
    raw3 = open(back2, "rb").read()
    gain_back2 = None
    if len(raw3) >= 28 and struct.unpack_from("<I", raw3, 20)[0] >= 1:
        gain_back2 = struct.unpack_from("<f", raw3, 24)[0]
    check(rc == 1 and gain_back2 is not None
          and abs(gain_back2 - 0.75) < 1e-6,
          f"[vst2] .fxp 参数生效：回存 gain={gain_back2} == 0.75")
    # 还原探针状态（AUR2 正本）。
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, aur2.encode())
    check(rc == 1, f"[vst2] AUR2 正本可再加载（rc={rc}）")
    lib.auradsp_destroy(H)

    # 桥加载（进程模式）：32 位 VST2 经 x86 宿主加载出声——补齐
    # 此前只有深扫口径的位桥覆盖（活体加载 + 跨位数环传输 +
    # 宿主内 effOpen 回调链）。直调 slot_load（id 为探针 fourcc
    # 定值，与 [x86] CLAP 桥节同法）。IA32 不可执行的平台整段
    # SKIP（判定与桥节同法：无参运行宿主应以参数校验 rc=1 退出）。
    if not have32:
        return
    host86 = os.path.join(os.path.dirname(lib_path), "plugin_host_x86")
    if not os.path.isfile(host86):
        print("  SKIP [vst2] 桥加载：引擎旁无 plugin_host_x86")
        return
    try:
        probe = subprocess.run([host86], capture_output=True, timeout=600)
        runnable = probe.returncode == 1
    except OSError:
        runnable = False
    if not runnable:
        print("  SKIP [vst2] 桥加载活体半：本机不可执行 32 位二进制"
              "（CI/真机执行）")
        return
    os.environ["AURA_PLUGIN_HOST_MODE"] = "process"
    H = None
    try:
        h = lib.auradsp_create(48000.0, 4096)
        check(bool(h), "[vst2-x86] auradsp_create 成功")
        if not h:
            return
        H = ctypes.c_void_p(h)
        rc = lib.auradsp_plugin_slot_load(H, 0, p32.encode(), b"41757261")
        check(rc == 1, f"[vst2-x86] 32 位 VST2 经桥 slot_load 成功（rc={rc}）")
        if rc != 1:
            return
        sbuf = ctypes.create_string_buffer(65536)
        lib.auradsp_plugin_slot_get_status(H, 0, sbuf, 65536)
        st = json.loads(sbuf.value.decode())
        check(st.get("remoteMode") is True,
              "[vst2-x86] status remoteMode=true（确实走了隔离宿主）")
        hosts86 = own_host_pids("plugin_host_x86")
        check(len(hosts86) >= 1,
              f"[vst2-x86] 本进程子进程 plugin_host_x86 在位（pids={hosts86}）")
        lib.auradsp_plugin_slot_set_bypass(H, 0, 0)
        src = (ctypes.c_float * 2048)()
        dst = (ctypes.c_float * 2048)()
        for i in range(2048):
            src[i] = 0.8
        peak = process_peak(lib, H, src, dst)
        check(abs(peak - 0.4) < 1e-3,
              f"[vst2-x86] 跨位数环传输 process 峰值 {peak:.4f} == 0.8×0.5")
        lib.auradsp_plugin_slot_unload(H, 0)
    finally:
        if H is not None:
            lib.auradsp_destroy(H)
        os.environ.pop("AURA_PLUGIN_HOST_MODE", None)


def run_vst3_chain(lib, tmp, cxx):
    """VST3 活体链（2026-11-04，关闭审查观察项 O3）：自建最小 VST3
    探针（test/smoke/probe_vst3.cpp，单组件模型、增益 0.5），在
    Linux 上首次对真实 VST3 二进制断言完整链：深扫工厂真值
    （name/vendor/id）→ slot_load → hasActive → process 峰值
    0.8×0.5。此前 Linux 的 VST3 只有扫描/路由级验证、内层靠
    CLAP 探针充任。平文件形（*.vst3 单文件）入链；bundle 形的
    内层解析由 bundle 节与深扫节覆盖。"""
    vdir = os.path.join(tmp, "vst3chain")
    os.makedirs(vdir)
    out = os.path.join(vdir, "ProbeVST3.vst3")
    r = subprocess.run(
        [cxx, "-shared", "-fPIC", "-O2", "-std=c++17",
         "-I", os.path.join(ROOT, "vendor", "plugin-api"),
         os.path.join(TEST_DIR, "smoke", "probe_vst3.cpp"), "-o", out],
        capture_output=True, text=True, errors="replace", timeout=600)
    check(r.returncode == 0 and os.path.isfile(out),
          "[vst3] 探针编译成功" +
          ("" if r.returncode == 0 else f"（{r.stderr.strip()[:160]}）"))
    if r.returncode != 0:
        return
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    h = lib.auradsp_create(48000.0, 4096)
    check(bool(h), "[vst3] auradsp_create 成功")
    if not h:
        return
    H = ctypes.c_void_p(h)
    n = lib.auradsp_plugin_scan(H, vdir.encode(), 1)
    check(n >= 1, f"[vst3] 深扫找到探针（n={n}）")
    buf = ctypes.create_string_buffer(262144)
    rc = lib.auradsp_plugin_get_all(H, buf, 262144)
    items = json.loads(buf.value.decode()) if rc >= 1 else []
    it = items[0] if items else {}
    check(it.get("name") == "Probe VST3 Gain"
          and it.get("format") == "VST3",
          f"[vst3] 深扫工厂真值 name/format"
          f"（{it.get('name')}/{it.get('format')}）")
    check(it.get("vendor") == "AuraDSP Probe" and bool(it.get("id")),
          f"[vst3] 深扫 vendor/id 在位（{it.get('vendor')}）")
    if not items:
        lib.auradsp_destroy(H)
        return
    rc = lib.auradsp_plugin_slot_load(
        H, 0, it["path"].encode(), it["id"].encode())
    check(rc == 1, f"[vst3] slot_load 成功（rc={rc}）")
    if rc != 1:
        lib.auradsp_destroy(H)
        return
    sbuf = ctypes.create_string_buffer(65536)
    lib.auradsp_plugin_slot_get_status(H, 0, sbuf, 65536)
    st = json.loads(sbuf.value.decode())
    check(st.get("hasActive") is True, "[vst3] status hasActive=true")
    lib.auradsp_plugin_slot_set_bypass(H, 0, 0)
    src = (ctypes.c_float * 2048)()
    dst = (ctypes.c_float * 2048)()
    for i in range(2048):
        src[i] = 0.8
    peak = process_peak(lib, H, src, dst)
    check(abs(peak - 0.4) < 1e-3,
          f"[vst3] process 峰值 {peak:.4f} == 0.8×0.5（VST3 实例真实生效）")
    # 预设上限行为断言（2026-11-08 审计补覆盖）：PLG-01 的 256MiB
    # 上限此前只有源码不变量断言，这里以稀疏文件行为验证——超限
    # 文件必须在分配前被拒（load_preset 返回 0 且不挂死）。
    lib.auradsp_plugin_slot_load_preset.restype = ctypes.c_int32
    lib.auradsp_plugin_slot_load_preset.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p]
    big = os.path.join(vdir, "big.aurapreset")
    with open(big, "wb") as f:
        f.seek(256 * 1024 * 1024)
        f.write(b"\0")
    rc = lib.auradsp_plugin_slot_load_preset(H, 0, big.encode())
    check(rc == 0, f"[vst3] 超 256MiB 预设被拒（rc={rc}）")
    lib.auradsp_destroy(H)


def run_deep_scan(lib, lib_path, tmp, cc, cxx):
    """深扫断言（2026-11-04，扫描归属重构 996eeef + D-8 的 Linux 验收）：
    重构后扫描由引擎本地承载、深扫按位数分派宿主代查，此前只有
    Windows 口径的 arch/metadata 冒烟覆盖该行为（Linux 上 SKIP）。
    本节按实测契约断言：
    - 快扫（deep=0）全格式纯文件头：name=文件 stem、id 为空（D-8）；
    - 深扫 64 位：默认（宿主分派）与 AURA_PLUGIN_DEEP_SCAN=inproc
      两路都给出工厂真值（name/vendor/id 与 CLAP 探针描述符一致）；
    - 深扫 32 位：IA32 可执行的平台（CI/真机）经 x86 宿主给工厂
      真值且 compatible；IA32 不可执行的平台（本 VM）回落浅层条目
      （name=stem），兼容性仍随位桥在位为 true；
    - 位桥缺失态：临时移走 plugin_host_x86 后，32 位条目（快扫与
      深扫）必须 compatible=false 且文案指明缺 plugin_host_x86，
      64 位真值不受影响（finally 中恢复工件）。"""
    ddir = os.path.join(tmp, "deepscan")
    os.makedirs(ddir)
    src = os.path.join(TEST_DIR, "smoke", "probe_gain.c")
    inc = os.path.join(ROOT, "vendor", "plugin-api")

    def build(args, out):
        r = subprocess.run([cc, *args, "-shared", "-fPIC", "-O2",
                            "-I", inc, src, "-o", out],
                           capture_output=True, text=True, errors="replace", timeout=600)
        return r.returncode == 0

    p64 = os.path.join(ddir, "probe64.clap")
    if not build([], p64):
        print("  SKIP 深扫节：64 位探针编译失败")
        return

    # VST3 探针（C++）：同一目录共存，验证深扫对 VST3 的工厂真值。
    vst3_src = os.path.join(TEST_DIR, "smoke", "probe_vst3.cpp")

    def build_vst3(args, out):
        if not cxx:
            return False
        r = subprocess.run([cxx, *args, "-shared", "-fPIC", "-O2",
                            "-std=c++17", "-I", inc, vst3_src, "-o", out],
                           capture_output=True, text=True, errors="replace", timeout=600)
        return r.returncode == 0 and os.path.isfile(out)

    v64 = os.path.join(ddir, "probe64.vst3")
    have_v64 = build_vst3([], v64)
    if not have_v64:
        print("  SKIP 深扫 VST3 半：探针编译失败")
    v32 = os.path.join(ddir, "probe32.vst3")
    have_v32 = False
    p32 = os.path.join(ddir, "probe32.clap")
    have32 = build(["-m32"], p32)
    if not have32:
        print("  SKIP 深扫 32 位半：-m32 编译不可用（缺 multilib）")
    have_v32 = build_vst3(["-m32"], v32) if have32 else False

    # IA32 执行能力探测：决定 32 位深扫断言走真值路还是回落路。
    ia32_exec = False
    if have32:
        hello = os.path.join(tmp, "hello32")
        r = subprocess.run([cc, "-m32", "-xc", "-", "-o", hello],
                           input="int main(){return 42;}",
                           capture_output=True, text=True, errors="replace", timeout=600)
        if r.returncode == 0:
            try:
                ia32_exec = subprocess.run(
                    [hello], capture_output=True, timeout=600).returncode == 42
            except OSError:
                ia32_exec = False

    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]

    def scan(deep):
        h = lib.auradsp_create(48000.0, 4096)
        if not h:
            return {}
        H = ctypes.c_void_p(h)
        n = lib.auradsp_plugin_scan(H, ddir.encode(), deep)
        buf = ctypes.create_string_buffer(262144)
        rc = lib.auradsp_plugin_get_all(H, buf, 262144)
        items = json.loads(buf.value.decode()) if rc >= 1 else []
        lib.auradsp_destroy(H)
        return {os.path.basename(it.get("path", "")): it for it in items}

    def factory_ok(it):
        return (it is not None and it.get("name") == "Probe Gain"
                and it.get("vendor") == "AuraDSP Probe"
                and it.get("id") == "com.auradsp.probe.gain")

    def factory_ok_vst3(it):
        return (it is not None and it.get("name") == "Probe VST3 Gain"
                and it.get("vendor") == "AuraDSP Probe"
                and it.get("format") == "VST3"
                and bool(it.get("id")))

    saved = {k: os.environ.get(k)
             for k in ("AURA_PLUGIN_HOST_MODE", "AURA_PLUGIN_DEEP_SCAN")}
    try:
        os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
        os.environ.pop("AURA_PLUGIN_DEEP_SCAN", None)

        m = scan(0)
        q = m.get("probe64.clap")
        check(q is not None and q.get("name") == "probe64"
              and q.get("id") == "",
              "[deep] 快扫纯文件头：name=stem 且 id 空（D-8）")
        if have_v64:
            qv = m.get("probe64.vst3")
            check(qv is not None and qv.get("name") == "probe64"
                  and qv.get("id") == "",
                  "[deep] 快扫 VST3 同为纯文件头（D-8 全格式统一）")
        m = scan(1)
        check(factory_ok(m.get("probe64.clap")),
              "[deep] 深扫 64 位（默认宿主分派）给出工厂真值")
        if have_v64:
            check(factory_ok_vst3(m.get("probe64.vst3")),
                  "[deep] 深扫 VST3 64 位（默认宿主分派）给出工厂真值")
        os.environ["AURA_PLUGIN_DEEP_SCAN"] = "inproc"
        m = scan(1)
        check(factory_ok(m.get("probe64.clap")),
              "[deep] 深扫 64 位（inproc 回退）给出工厂真值")
        if have_v64:
            check(factory_ok_vst3(m.get("probe64.vst3")),
                  "[deep] 深扫 VST3 64 位（inproc 回退）给出工厂真值")
        os.environ.pop("AURA_PLUGIN_DEEP_SCAN", None)

        if have32:
            m = scan(1)
            d32 = m.get("probe32.clap")
            if ia32_exec:
                check(factory_ok(d32)
                      and d32.get("isCompatible") is True,
                      "[deep] 深扫 32 位经 x86 宿主给出工厂真值")
                if have_v32:
                    check(factory_ok_vst3(m.get("probe32.vst3")),
                          "[deep] 深扫 VST3 32 位经 x86 宿主给出工厂真值")
            else:
                check(d32 is not None and d32.get("name") == "probe32"
                      and d32.get("is64Bit") is False
                      and d32.get("isCompatible") is True,
                      "[deep] 深扫 32 位（IA32 不可执行）回落浅层且随位桥兼容")
                if have_v32:
                    dv = m.get("probe32.vst3")
                    check(dv is not None and dv.get("name") == "probe32"
                          and dv.get("isCompatible") is True,
                          "[deep] 深扫 VST3 32 位（IA32 不可执行）回落浅层且随位桥兼容")

        # 位桥缺失态：移走 x86 宿主后 32 位必须明确不可兼容。
        x86_exe = os.path.join(os.path.dirname(lib_path), "plugin_host_x86")
        hidden = x86_exe + ".gate_hidden"
        had_exe = os.path.isfile(x86_exe)
        if had_exe:
            os.rename(x86_exe, hidden)
        try:
            if have32:
                for deep in (0, 1):
                    m = scan(deep)
                    d32 = m.get("probe32.clap")
                    check(d32 is not None
                          and d32.get("isCompatible") is False
                          and "plugin_host_x86" in (
                              d32.get("errorMessage") or ""),
                          f"[deep] 位桥缺失时 32 位明确不兼容（deep={deep}）")
            m = scan(1)
            check(factory_ok(m.get("probe64.clap")),
                  "[deep] 位桥缺失不影响 64 位深扫真值")
        finally:
            if had_exe:
                os.rename(hidden, x86_exe)
    finally:
        for k, v in saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


def run_x86_bridge(lib, lib_path, cc):
    """32 位桥活体：直调 slot_load（不经扫描——深扫的工厂探测在
    x64 宿主内无法加载 32 位模块，那是扫描路由的后续议题；本节
    验证加载路由 + 跨位数 IPC/环传输）。本机不可执行 32 位二进
    制时自 SKIP（CI 的 ubuntu-latest 可实跑）。"""
    host86 = os.path.join(os.path.dirname(lib_path), "plugin_host_x86")
    if not os.path.isfile(host86):
        print("  SKIP x86 桥半：引擎旁无 plugin_host_x86"
              "（AURADSP_BUILD_HOST_X86=OFF 时预期内）")
        return
    with open(host86, "rb") as f:
        ident = f.read(5)
    check(len(ident) == 5 and ident[4] == 1,
          "[x86] plugin_host_x86 是 ELFCLASS32 二进制")
    # 32 位可执行性探测：无参运行应以参数校验 rc=1 退出；
    # 段错误（如 VM 禁用 IA32 仿真）则本节活体半跳过。
    try:
        probe = subprocess.run([host86], capture_output=True, timeout=600)
    except OSError as e:
        print(f"  SKIP x86 桥活体半：plugin_host_x86 不可执行（{e}；"
              f"工件流转丢失 +x 时的预期形态，客户端已按缺失回落）")
        return
    if probe.returncode != 1:
        print(f"  SKIP x86 桥活体半：本机不可执行 32 位二进制"
              f"（探测 rc={probe.returncode}；真机/CI 另行验证）")
        return
    tmp_obj = tempfile.TemporaryDirectory(prefix="auradsp_plug_gate32_",
                                          ignore_cleanup_errors=True)
    tmp = tmp_obj.name
    atexit.register(tmp_obj.cleanup)  # 异常早退亦清理（cleanup 幂等）
    plug_dir = os.path.join(tmp, "plugins")
    os.makedirs(plug_dir)
    out = os.path.join(plug_dir, "ProbeGain32.clap")
    r = subprocess.run(
        [cc, "-m32", "-shared", "-fPIC", "-O2",
         "-I", os.path.join(ROOT, "vendor", "plugin-api"),
         os.path.join(TEST_DIR, "smoke", "probe_gain.c"), "-o", out],
        capture_output=True, text=True, errors="replace", timeout=600)
    if r.returncode != 0:
        print("  SKIP x86 桥活体半：-m32 编译不可用（缺 multilib）")
        tmp_obj.cleanup()
        return
    lib.auradsp_create.restype = ctypes.c_void_p
    lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    os.environ["AURA_PLUGIN_HOST_MODE"] = "process"
    H = None
    try:
        h = lib.auradsp_create(48000.0, 4096)
        check(bool(h), "[x86] auradsp_create 成功")
        if not h:
            return
        H = ctypes.c_void_p(h)
        rc = lib.auradsp_plugin_slot_load(
            H, 0, out.encode(), b"com.auradsp.probe.gain")
        check(rc == 1, f"[x86] 32 位插件 slot_load 成功（rc={rc}）")
        if rc != 1:
            return
        sbuf = ctypes.create_string_buffer(65536)
        lib.auradsp_plugin_slot_get_status(H, 0, sbuf, 65536)
        st = json.loads(sbuf.value.decode())
        check(st.get("remoteMode") is True, "[x86] status remoteMode=true")
        hosts86 = own_host_pids("plugin_host_x86")
        check(len(hosts86) >= 1,
              f"[x86] 本进程子进程 plugin_host_x86 在位（pids={hosts86}，路由命中桥宿主）")
        check(lib.auradsp_plugin_slot_set_bypass(H, 0, 0) == 1,
              "[x86] set_bypass(0) 成功")
        src = (ctypes.c_float * 2048)()
        dst = (ctypes.c_float * 2048)()
        for i in range(2048):
            src[i] = 0.8
        peak = process_peak(lib, H, src, dst)
        check(abs(peak - 0.4) < 1e-3,
              f"[x86] 跨位数环传输 process 峰值 {peak:.4f} == 0.4")
        check(lib.auradsp_plugin_slot_unload(H, 0) == 1,
              "[x86] slot_unload 成功")
    finally:
        if H is not None:
            lib.auradsp_destroy(H)
        os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
        tmp_obj.cleanup()


def live_chain():
    lib_path = engine_artifact.find_engine_lib()
    if not lib_path or not os.path.isfile(lib_path):
        print("  SKIP 活体半：未找到已构建的引擎产物"
              "（先 cmake --preset linux-x64 构建，或 CI 下载 J2 产物）")
        return
    cc = None
    for cand in ("cc", "gcc", "clang"):
        if subprocess.run(["which", cand], capture_output=True, timeout=600).returncode == 0:
            cc = cand
            break
    if not cc:
        print("  SKIP 活体半：无 C 编译器可编译门禁插件资产")
        return
    tmp_obj = tempfile.TemporaryDirectory(prefix="auradsp_plug_gate_",
                                          ignore_cleanup_errors=True)
    tmp = tmp_obj.name
    atexit.register(tmp_obj.cleanup)  # 异常早退亦清理（cleanup 幂等）
    plug_dir = os.path.join(tmp, "plugins")
    os.makedirs(plug_dir)
    out = os.path.join(plug_dir, "ProbeGain.clap")
    r = subprocess.run(
        [cc, "-shared", "-fPIC", "-O2",
         "-I", os.path.join(ROOT, "vendor", "plugin-api"),
         os.path.join(TEST_DIR, "smoke", "probe_gain.c"), "-o", out],
        capture_output=True, text=True, errors="replace", timeout=600)
    check(r.returncode == 0 and os.path.isfile(out),
          "门禁 CLAP 资产编译成功" +
          ("" if r.returncode == 0 else f"（{r.stderr.strip()[:160]}）"))
    if r.returncode != 0:
        tmp_obj.cleanup()
        return

    cxx = None
    for cand in ("g++", "c++", "clang++"):
        if subprocess.run(["which", cand], capture_output=True, timeout=600).returncode == 0:
            cxx = cand
            break
    lib = ctypes.CDLL(lib_path)
    os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
    run_chain(lib, plug_dir, "inproc")
    run_bundle_scan(lib, tmp, cc)
    run_deep_scan(lib, lib_path, tmp, cc, cxx)
    if cxx:
        run_vst3_chain(lib, tmp, cxx)
        run_vst2_chain(lib, lib_path, tmp, cc, cxx)
        run_editor_chain(lib, tmp, cc, cxx)
    else:
        print("  SKIP VST3/VST2 活体节：无 C++ 编译器")

    host_exe = os.path.join(os.path.dirname(lib_path), "plugin_host_x64")
    # 引擎口味判定：REMOTE 构建的 .so 内嵌宿主名文字（客户端定位
    # 用）；INPROC 裁剪构建没有。混合状态（裁剪引擎 + 残留宿主）
    # 下 remote 半无从成立，按 SKIP 处理而非误红。
    with open(lib_path, "rb") as f:
        engine_remote = b"plugin_host_x64" in f.read()
    if os.path.isfile(host_exe) and engine_remote:
        os.environ["AURA_PLUGIN_HOST_MODE"] = "process"
        try:
            run_chain(lib, plug_dir, "remote")
        finally:
            os.environ.pop("AURA_PLUGIN_HOST_MODE", None)
    else:
        print("  SKIP remote 半：引擎旁无 plugin_host_x64 或引擎为"
              "进程内裁剪构建（REMOTE=OFF 时预期内）")
    try:
        run_x86_bridge(lib, lib_path, cc)
    finally:
        tmp_obj.cleanup()


def main():
    print("smoke_linux_plugin_host:")
    source_invariants()
    live_chain()
    if FAILS:
        print(f"smoke_linux_plugin_host: FAIL ({len(FAILS)})")
        return 1
    print("smoke_linux_plugin_host: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
