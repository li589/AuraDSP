# -*- coding: utf-8 -*-
"""smoke_plugin_probe_api — 挂载前预检（P1）的三层接线（2026-12-07）。

预检的价值全在「隔离」：插件在模块初始化里崩掉时，只有宿主进程该死，
本进程要活着把原因报回去。因此这条链上任何一处退回进程内加载，预检就
失去意义。本门禁锁接线与语义，不锁实现细节：

  C API      auradsp_plugin_probe 声明/实现签名与错误码集合一致
  Manager    probePluginViaHost 声明与实现在位
  隔离语义  实现里必须走 remoteScanClientFor（宿主），且不得调用
             driver->queryMetadata（进程内加载）
  崩溃归因  queryMetadata 失败后用 alive() 区分 host-crashed 与 probe-failed
  裁剪构建  AURADSP_HOST_INPROC 下必须显式返回 host-unavailable，不退回进程内
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PUBLIC = os.path.join(ROOT, "engine", "auradsp_engine.h")
ABI = os.path.join(ROOT, "engine", "plugins", "integration", "plugin_abi.cpp")
STUB = os.path.join(ROOT, "engine", "plugins", "integration", "plugin_abi_stub.cpp")
HOST_H = os.path.join(ROOT, "engine", "plugins", "api", "plugin_host.h")
SCANNER = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def body_of(text, signature):
    """取 `signature` 起、到同名层级配平大括号为止的函数体。"""
    i = text.find(signature)
    if i < 0:
        return ""
    j = text.find("{", i)
    if j < 0:
        return ""
    depth = 0
    for k in range(j, len(text)):
        if text[k] == "{":
            depth += 1
        elif text[k] == "}":
            depth -= 1
            if depth == 0:
                return text[j:k + 1]
    return ""


def main():
    public = read(PUBLIC)
    abi = read(ABI)
    host_h = read(HOST_H)
    scanner = read(SCANNER)

    print("C API 声明与实现")
    check("public header 声明 auradsp_plugin_probe",
          "auradsp_plugin_probe" in public)
    probe = body_of(abi, "int auradsp_plugin_probe")
    check("plugin_abi.cpp 实现 auradsp_plugin_probe", bool(probe))

    print("错误码集合一致（声明有文档，产生方或透传方有分支）")
    # 产生方是 PluginHostManager::probePluginViaHost（scanner），
    # plugin_abi 只负责透传——两处任一出现即算接线到位。
    for code in ("invalid-arg", "buffer-too-small", "host-unavailable",
                 "host-crashed", "probe-failed", "empty-result"):
        in_doc = code in public
        in_src = (code in abi) or (code in scanner)
        check(f"错误码 {code}：声明有文档、实现侧有分支",
              in_doc and in_src,
              f"doc={in_doc} src={in_src}")

    print("Manager 接口")
    check("plugin_host.h 声明 probePluginViaHost",
          "probePluginViaHost" in host_h)
    impl = body_of(scanner, "bool PluginHostManager::probePluginViaHost")
    check("plugin_scanner.cpp 实现 probePluginViaHost", bool(impl))

    print("隔离语义：必须走宿主，不得退回进程内")
    check("实现经 remoteScanClientFor 选宿主",
          "remoteScanClientFor(path)" in impl)
    check("实现调用宿主 queryMetadata",
          "client->queryMetadata(" in impl)
    check("实现不调用进程内 driver->queryMetadata",
          "driver->queryMetadata" not in impl,
          "预检退回进程内后，插件崩会把引擎一起带走")

    print("崩溃归因")
    check("失败后用 alive() 区分宿主死亡",
          "client->alive()" in impl and "host-crashed" in impl)
    check("存活时归为 probe-failed", "probe-failed" in impl)

    print("裁剪构建：显式不可用，不静默退回")
    check("AURADSP_HOST_INPROC 分支存在",
          "AURADSP_HOST_INPROC" in scanner)
    # 取实现里 #else 之后的部分，确认它返回 host-unavailable
    tail = impl.split("#else")[-1] if "#else" in impl else ""
    check("裁剪分支返回 host-unavailable",
          "host-unavailable" in tail,
          "裁剪构建下未显式声明不可用")
    check("裁剪分支返回前不调用 queryMetadata",
          "queryMetadata" not in tail,
          "裁剪分支仍在尝试进程内查询")

    print("裁剪桩：AURADSP_ENABLE_PLUGINS=OFF 的独立编译单元同接口")
    # 2026-12-07：Android NDK 裁剪构建实踩——正式实现加了 probe 而
    # plugin_abi_stub.cpp 漏桩，链接缺符号。桩与正式实现必须同步增减接口。
    stub = read(STUB)
    stub_probe = body_of(stub, "int auradsp_plugin_probe")
    check("plugin_abi_stub.cpp 实现 auradsp_plugin_probe",
          bool(stub_probe),
          "裁剪构建漏桩：链接时缺 auradsp_plugin_probe")
    check("桩显式返回 host-unavailable（不伪装可用）",
          "host-unavailable" in stub_probe)

    print("Dart 侧接线（isolate 调用 + 事件回传 + 状态层处理）")
    dart_root = os.path.join(ROOT, "app", "auradsp_app", "lib")
    ffi = read(os.path.join(dart_root, "engine", "auradsp_ffi.dart"))
    iso = read(os.path.join(dart_root, "engine", "audio_isolate.dart"))
    events = read(os.path.join(dart_root, "core", "state", "state_events.dart"))
    tables = read(os.path.join(dart_root, "core", "plugins",
                              "plugin_manager_tables.dart"))

    check("FFI 绑定 auradsp_plugin_probe", "auradsp_plugin_probe" in ffi)
    check("isolate 有 probePluginPath 封装", "probePluginPath(" in iso)
    check("加载前调用预检", "probePluginPath(l, h, path)" in iso)
    check("崩溃时发 pluginProbeCrashed 并中止本次加载",
          "'evt': 'pluginProbeCrashed'" in iso and "return;" in iso)
    check("展开时发 pluginProbeExpanded", "'evt': 'pluginProbeExpanded'" in iso)
    check("id 为空时取预检第一条",
          "loadId.isEmpty" in iso and "probe.plugins.first" in iso)
    check("宿主不可用时继续原加载（不让预检成为新失败源）",
          "continue original load" in iso)
    check("状态层分发两个新事件",
          "'pluginProbeCrashed'" in events and "'pluginProbeExpanded'" in events)
    check("崩溃登记进既有 _loadQuarantine（不新造名单）",
          "onPluginProbeCrashed" in tables and "_loadQuarantine.add(" in tables)
    # 2026-12-07 业主实测：LSP 的 .clap 有 198 个插件（JSON ≈122 KiB），
    # 固定 64 KiB 缓冲会回 buffer-too-small，调用方按"继续原加载"降级，
    # 展开事件根本不发——表现就是"挂载后也只有一个插件，必须深扫才出包裹"。
    check("预检缓冲按需扩容（不得固定 64 KiB）",
          "buffer-too-small" in iso and "outCap *= 4" in iso,
          "缓冲不会扩容：一包上百条时静默降级为单插件加载")
    check("扩容有上限且如实放弃",
          "maxCap" in iso, "无上限扩容会在大包上吃满内存")
    check("展开按归一化路径替换（大小写/斜杠/bundle 层级）",
          "_samePluginSource" in tables,
          "精确比较会让快扫的文件级条目残留成第二条")
    check("展开事件幂等（每次挂载都会预检一次）",
          "existingExpanded" in tables and "metaIds.contains(e.id)" in tables,
          "重复展开会把同一批条目追加两次")
    json_cpp = read(os.path.join(ROOT, "engine", "plugins", "driver",
                                 "plugin_json.cpp"))
    check("快扫标记进 JSON（UI 才能标「包」）",
          "fromQuickScan" in json_cpp)
    # 2026-12-07 第三轮：缓存唯一键必须含 id。一包多插件共享 path，旧键
    # `<path>\0<format>` 会把整包压成一条，展开后下一次 saveCache 又折叠，
    # 表现为"加载后依然不显示包裹"（LSP .clap 198 个插件实测）。
    cache = read(os.path.join(dart_root, "core", "plugins",
                              "plugin_manager_cache.dart"))
    check("缓存唯一键是独立函数（落盘/读盘共用）",
          "String pluginCacheKey(" in cache)
    check("唯一键含 id",
          "'\u0000${p.id}" in cache or "${p.id}" in cache,
          "缓存键不含 id：同包条目会被 path 去重压成一条")
    check("落盘与读盘都走 pluginCacheKey",
          cache.count("pluginCacheKey(p)") >= 1 and
          cache.count("pluginCacheKey(e)") >= 1,
          "仍有一处按 path+format 去重")

    print("P2 包裹（一包多插件在列表中的呈现）")
    list_ui = read(os.path.join(dart_root, "features", "plugins",
                                "plugins_list.dart"))
    check("行模型有包裹类型",
          "bundleHeader" in list_ui and "_PluginRow.bundle(" in list_ui)
    check("按 path 聚合、要求 id 互不相同",
          "byPath" in list_ui and "distinctIds" in list_ui)
    check("包裹折叠独立记账（不与厂商分组共用）",
          "_collapsedBundles" in list_ui)
    check("包裹内子项缩进", "nested ? 26 : 12" in list_ui)
    check("预检结果替换旧条目（快扫的就地变包裹）",
          "_plugins.removeWhere" in tables)
    # 业主 2026-12-07 明确要求：包裹头右侧没有挂载按钮。
    bundle_hdr = body_of(list_ui, "class _BundleHeader")
    check("包裹头存在", bool(bundle_hdr))
    check("包裹头无挂载入口",
          "onLoad" not in bundle_hdr and "onPressed" not in bundle_hdr,
          "头行出现了挂载入口，违背「挂载是子项粒度」")

    print("P3 隔离名单条目化（path + id）")
    slots = read(os.path.join(dart_root, "core", "plugins",
                              "plugin_manager_slots.dart"))
    session = read(os.path.join(dart_root, "core", "state",
                                "state_session.dart"))
    check("条目类存在", "class LoadQuarantineEntry" in tables)
    check("精确匹配用 path + id",
          "m.path != path" in tables and "m.id == id" in tables,
          "细化后仍按子串整包匹配")
    check("旧字符串条目可读入（不丢历史）",
          "json is String" in tables and "reason: 'legacy'" in tables)
    check("崩溃日记记录 id（崩溃后才能精确归因）", "'id': meta.id" in tables)
    check("会话回放按 path+id 判断", "isLoadCrashKnownSlot(" in session)
    check("旧子串条目在回放路径仍保守拦截",
          "lp.contains(e.pattern)" in tables)
    check("二次点击 = 强制尝试一次", "_lastBlockedByQuarantine" in slots)
    check("tuning 占位已进持久化", "'tuning'" in tables)

    print("smoke_plugin_probe_api: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
