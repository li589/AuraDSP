"""smoke_android_runtime_base.py — Android 运行时底座门禁（M-A2 收尾）。

契约（全部可在源码层证伪，不依赖真机）：
  1. 清单声明前台服务三件套权限（FOREGROUND_SERVICE / _MEDIA_PLAYBACK / POST_NOTIFICATIONS）；
  2. `AuraForegroundService` 以 mediaPlayback 类型、exported=false 注册；
  3. 应用名走 `@string/app_name`，且 en / zh 两份 strings.xml 都定义；
  4. SAF 桥与前台服务通道在两端的名字、方法名、大小上限一致；
  5. SAF 桥具备穿越防护、超限即删半截、空文件判失败；
  6. 组合根在 Android 上装配 AndroidSafDialog / AndroidForegroundService，
     其它平台落 Null 实现；
  7. 生命周期接线：paused 起服务、resumed 停服务（M-A2 的"骨架"语义）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "app", "auradsp_app")
ANDROID = os.path.join(APP, "android", "app", "src", "main")
KOTLIN = os.path.join(ANDROID, "kotlin", "com", "auradsp", "app")
LIB = os.path.join(APP, "lib")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def main():
    manifest = read(os.path.join(ANDROID, "AndroidManifest.xml"))
    activity = read(os.path.join(KOTLIN, "MainActivity.kt"))
    service = read(os.path.join(KOTLIN, "AuraForegroundService.kt"))
    saf = read(os.path.join(KOTLIN, "SafBridge.kt"))
    adapters = read(os.path.join(LIB, "platform", "adapters.dart"))
    main_dart = read(os.path.join(LIB, "main.dart"))
    saf_dart = read(os.path.join(LIB, "platform", "dialogs", "android_saf_dialog.dart"))
    svc_dart = read(os.path.join(LIB, "platform", "service", "foreground_service_android.dart"))
    port_dart = read(os.path.join(LIB, "platform", "port", "foreground_service.dart"))

    # 1. 权限
    for perm in [
        "android.permission.FOREGROUND_SERVICE",
        "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
        "android.permission.POST_NOTIFICATIONS",
    ]:
        check(f"清单声明 {perm.split('.')[-1]}", perm in manifest)

    # 2. 服务注册
    check("注册 AuraForegroundService", 'android:name=".AuraForegroundService"' in manifest)
    check("服务 exported=false", 'android:exported="false"' in manifest.split("AuraForegroundService")[1][:400])
    check(
        # M-A3 起类型是 mediaPlayback|mediaProjection 的并集：保活 + 捕获
        # 同一个服务实例承载（两个 mediaPlayback FGS 并存会出现两张通知卡）。
        "服务类型含 mediaPlayback",
        'android:foregroundServiceType="mediaPlayback' in manifest,
    )

    # 3. 应用名单一来源
    check("label 指向 @string/app_name", 'android:label="@string/app_name"' in manifest)
    en = read(os.path.join(ANDROID, "res", "values", "strings.xml"))
    zh = read(os.path.join(ANDROID, "res", "values-zh", "strings.xml"))
    check("en strings 定义 app_name=AuraDSP", '<string name="app_name">AuraDSP</string>' in en)
    check("zh strings 定义 app_name=AuraDSP", '<string name="app_name">AuraDSP</string>' in zh)

    # 4. 两端通道/方法一致性
    check("SAF 通道常量在 Kotlin 侧", 'const val CHANNEL = "com.auradsp/saf"' in saf)
    check("SAF 通道名在 Dart 侧一致", "channelName = 'com.auradsp/saf'" in saf_dart)
    check("服务通道在 Kotlin 侧", '"com.auradsp/service"' in activity)
    check("服务通道名在 Dart 侧一致", "channelName = 'com.auradsp/service'" in svc_dart)
    for method in ['"openFile"', '"pickDirectory"']:
        check(f"MainActivity 处理 SAF 方法 {method}", method in activity)
    for method in ['"start"', '"stop"', '"status"']:
        check(f"MainActivity 处理服务方法 {method}", method in activity)
    check("Dart 侧调用 openFile", "'openFile'" in saf_dart)
    for method in ["'start'", "'stop'", "'status'"]:
        check(f"Dart 侧调用服务方法 {method}", method in svc_dart)

    # 5. 大小上限（两端数值必须相等，否则原生挡一套、Dart 挡另一套）
    k = re.search(r"MAX_BYTES[^=]*=\s*(\d+)L?\s*\*\s*1024\s*\*\s*1024", saf)
    d = re.search(r"maxImportBytes[^=]*=\s*(\d+)\s*\*\s*1024\s*\*\s*1024", saf_dart)
    check("Kotlin 侧有导入上限", k is not None)
    check("Dart 侧有导入上限", d is not None)
    if k and d:
        check("两端导入上限一致（64 MiB）", k.group(1) == d.group(1) == "64",
              f"{k.group(1)} vs {d.group(1)}")

    # 6. SAF 桥安全约束
    check("拒绝路径穿越（sanitize 去前导点）", "trimStart('.')" in saf)
    check("非法字符替换为下划线", "else '_'" in saf.replace('"', "'"))
    check("超限删除半截文件", "target.delete()" in saf)
    check("空文件判失败", 'IOException("empty file")' in saf)
    check("取消回 null（不当错误）", "result.success(null)" in saf)

    # 7. 目录选择在 Android 明确不支持
    check("Kotlin 明确回 unsupported", '"unsupported"' in activity)
    check("Dart 目录选择直接 null", "selectDirectory" in saf_dart and "return null;" in saf_dart)

    # 8. 通知与前台服务行为
    check("通知渠道 id 固定", 'CHANNEL_ID = "auradsp_keepalive"' in service)
    check("通知低打扰（IMPORTANCE_LOW）", "IMPORTANCE_LOW" in service)
    check("onStartCommand 不重启（START_NOT_STICKY）", "START_NOT_STICKY" in service)
    check("小图标 drawable 存在",
          os.path.isfile(os.path.join(ANDROID, "res", "drawable", "ic_stat_auradsp.xml")))
    check("服务引用小图标", "R.drawable.ic_stat_auradsp" in service)
    check("通知文案走资源（可本地化）", "R.string.notif_keepalive_text" in service)

    # 9. 组合根装配
    check("Android 装配 AndroidSafDialog", "os == 'android'" in adapters and "AndroidSafDialog()" in adapters)
    check("Android 装配 AndroidForegroundService", "AndroidForegroundService()" in adapters)
    check("默认落空实现", "NullForegroundService()" in adapters)
    check("端口契约含 supported", "bool get supported" in port_dart)

    # 10. 生命周期接线
    check("paused 起服务", "AppLifecycleState.paused" in main_dart and "keepAlive.start()" in main_dart)
    check("resumed 停服务", "AppLifecycleState.resumed" in main_dart and "keepAlive.stop()" in main_dart)
    check("按端口能力门控", "keepAlive.supported" in main_dart)

    print()
    if FAIL:
        print(f"FAILED {len(FAIL)}: " + ", ".join(FAIL))
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
