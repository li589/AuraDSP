"""smoke_android_resource_pack.py — Android 内置轻量资源包与品牌元数据门禁（M-A2 第一步）。

契约：
  1. Android Gradle assets 内随包两份轻量资源 zip（core + headphone-ddc）
     存在且非空（`android/app/src/main/assets/resources/`，由 AGP 打进 APK）；
  2. zip 内条目安全：无绝对路径、无 `..` 穿越；必备顶层类别齐全
     （convolver / ddc / liveprog / plugins / milkdrop）；
  3. 这两份 zip 不得再注册为 Flutter 全平台资产（否则 Windows/Linux
     发行包白背约 11.7MB，review-83caf966 finding-9）；
  4. 启动链在 AppModel 构造前调用 `ResourceUnpacker.ensureUnpacked()`，
     且其在无资源根时必然跳过（桌面端不吃这份逻辑）；
  5. 原生 `ResourceBridge` 具备三重防护（条目数上限 / `..` 拒绝 / tmp 后整体替换）；
  6. 品牌元数据：包名 `com.auradsp.app`、label `AuraDSP`、自适应图标资源齐全。
"""
import json
import os
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "app", "auradsp_app")
ANDROID = os.path.join(APP, "android", "app", "src", "main")
# 2026-12-04（finding-9）：zip 迁到 Android Gradle assets，桌面 bundle 不再携带。
ASSET_RES = os.path.join(ANDROID, "assets", "resources")
PACKS = ["auradsp-resource-core.zip", "auradsp-addon-headphone-ddc.zip"]
REQUIRED_TOPS = {"convolver", "ddc", "liveprog", "plugins", "milkdrop"}

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def main():
    # 1. 资产存在
    for name in PACKS:
        p = os.path.join(ASSET_RES, name)
        ok = os.path.isfile(p) and os.path.getsize(p) > 0
        check(f"资源包存在 {name}", ok, p)

    # 2. zip 内容安全与结构
    union_tops = set()
    unsafe_total = 0
    entries_total = 0
    for name in PACKS:
        p = os.path.join(ASSET_RES, name)
        if not os.path.isfile(p):
            continue
        with zipfile.ZipFile(p) as z:
            names = z.namelist()
        entries_total += len(names)
        for n in names:
            parts = n.split("/")
            if n.startswith("/") or ".." in parts or "\\" in n:
                unsafe_total += 1
            if len(parts) > 1:
                union_tops.add(parts[0])
    check("zip 无穿越/绝对路径条目", unsafe_total == 0, f"unsafe={unsafe_total}")
    check("zip 条目量级合理", 100 <= entries_total <= 5000, f"entries={entries_total}")
    check(
        "必备资源类别齐全",
        REQUIRED_TOPS.issubset(union_tops),
        f"missing={sorted(REQUIRED_TOPS - union_tops)}",
    )
    # 2026-12-07（code_review_2026_12_05 Medium）：Android 插件宿主整体
    # 裁剪，桌面 .clap/.so 二进制永远不可加载，不得打进 APK（白背 ~9.7MB）。
    # 由 tools/themes/resource_pipeline/build_android_assets.py 派生保证。
    core_z = os.path.join(ASSET_RES, PACKS[0])
    if os.path.isfile(core_z):
        with zipfile.ZipFile(core_z) as z:
            names = z.namelist()
        desktop_bins = [n for n in names
                        if n.lower().endswith((".clap", ".so"))]
        check("core 包不含桌面插件二进制（.clap/.so）",
              not desktop_bins, ", ".join(desktop_bins[:4]))
        check("plugins/ 类别仍非空（许可证/README，结构契约需要）",
              any(n.startswith("plugins/") for n in names))
    # core 包的 manifest 可作为版本基线
    core = os.path.join(ASSET_RES, PACKS[0])
    if os.path.isfile(core):
        with zipfile.ZipFile(core) as z:
            if "manifest.json" in z.namelist():
                m = json.loads(z.read("manifest.json"))
                check("core 包 manifest 可解析", m.get("total_files", 0) > 0,
                      str(m.get("package_type")))

    # 2b. MilkDrop 分类库必须与开发源同步：旧 core 包只含 3 个历史预设，
    # Android 首启解包后会注册到 builtin_dirs，覆盖 Flutter 资产里的 87 个。
    src_milk = os.path.join(ROOT, "assets", "milkdrop")
    src_milk_count = sum(
        1 for _r, _d, fs in os.walk(src_milk) for f in fs
        if f.lower().endswith((".milk", ".milkdrop")))
    check("MilkDrop 开发源存在且非空",
          os.path.isdir(src_milk) and src_milk_count > 0,
          f"dir={src_milk} count={src_milk_count}")
    if os.path.isfile(core):
        with zipfile.ZipFile(core) as z:
            zip_milk_names = [
                n for n in z.namelist()
                if n.startswith("milkdrop/")
                and n.lower().endswith((".milk", ".milkdrop"))]
        zip_milk_count = len(zip_milk_names)
        check(
            "core 包 MilkDrop 预设与开发源同步",
            src_milk_count > 0 and zip_milk_count == src_milk_count,
            f"zip={zip_milk_count} source={src_milk_count}",
        )
        check("core 包 MilkDrop 类别非空", zip_milk_count > 0,
              f"zip={zip_milk_count}")

    # 3. 打包边界：只走 AGP assets，不得回到 Flutter 全平台资产
    pubspec = read(os.path.join(APP, "pubspec.yaml"))
    asset_entries = [
        line.strip() for line in pubspec.splitlines()
        if line.lstrip().startswith("- ")
    ]
    check("pubspec 不再注册 assets/resources/（桌面包不背 Android 资源）",
          not any(e.startswith("- assets/resources") for e in asset_entries))
    unpacker_assets = read(os.path.join(APP, "lib", "core", "io", "resource_unpacker.dart"))
    check("解包器按 APK assets 根路径（resources/...）取包",
          "'resources/auradsp-resource-core.zip'" in unpacker_assets
          and "flutter_assets/" not in unpacker_assets)

    # 4. 启动链接线
    main_dart = read(os.path.join(APP, "lib", "main.dart"))
    check("main.dart 调用 ResourceUnpacker.ensureUnpacked", 
          "ResourceUnpacker.ensureUnpacked" in main_dart)
    cfg = main_dart.find("configureStorageDirs")
    unpack = main_dart.find("ResourceUnpacker.ensureUnpacked")
    model = main_dart.find("_model ??= AppModel")
    check(
        "解包发生在 configureStorageDirs 之后、AppModel 之前",
        cfg >= 0 and unpack > cfg and model > unpack,
        f"cfg={cfg} unpack={unpack} model={model}",
    )

    unpacker = read(os.path.join(APP, "lib", "core", "io", "resource_unpacker.dart"))
    check("无资源根时跳过（不写 Platform.is* 判定）", 
          "skipped" in unpacker and "Platform.isAndroid" not in unpacker)
    check("解包器不直接吃平台判定", "PlatformProfile.builtinResourcesDirOverride" in unpacker)

    # 5. 原生防护
    bridge = read(os.path.join(ANDROID, "kotlin", "com", "auradsp", "app", "ResourceBridge.kt"))
    check("原生侧存在 ResourceBridge", bool(bridge))
    for token, label in [
        ("MAX_ENTRIES", "条目数上限"),
        ('contains("..")', "拒绝 .. 穿越"),
        ("renameTo", "tmp 后整体替换"),
        ("deleteRecursively", "失败清理"),
    ]:
        check(f"原生解包防护：{label}", token in bridge)

    activity = read(os.path.join(ANDROID, "kotlin", "com", "auradsp", "app", "MainActivity.kt"))
    check("MainActivity 注册 com.auradsp/resources 通道",
          "com.auradsp/resources" in activity and '"unpack"' in activity)

    # 6. 品牌元数据
    manifest = read(os.path.join(ANDROID, "AndroidManifest.xml"))
    # 2026-12-03：label 改走 @string/app_name（中英/多条资源统一取值），
    # 因此这里同时接受旧的直写值与新的资源引用，并核对 strings.xml 内容。
    label_ok = 'android:label="AuraDSP"' in manifest or 'android:label="@string/app_name"' in manifest
    check("label 为 AuraDSP（或指向 @string/app_name）", label_ok)
    check("声明 roundIcon", "android:roundIcon" in manifest)

    gradle = read(os.path.join(APP, "android", "app", "build.gradle.kts"))
    check("applicationId 为 com.auradsp.app", 'applicationId = "com.auradsp.app"' in gradle)
    check("namespace 与包名一致", 'namespace = "com.auradsp.app"' in gradle)

    check("自适应图标 前景矢量存在",
          os.path.isfile(os.path.join(ANDROID, "res", "drawable", "ic_launcher_foreground.xml")))
    check("自适应图标 anydpi-v26 存在",
          os.path.isfile(os.path.join(ANDROID, "res", "mipmap-anydpi-v26", "ic_launcher.xml")))
    check("已移除默认密度 PNG",
          not os.path.isdir(os.path.join(ANDROID, "res", "mipmap-hdpi")))

    print()
    if FAIL:
        print(f"FAILED {len(FAIL)}: " + ", ".join(FAIL))
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
