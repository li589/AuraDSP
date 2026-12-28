/*
 * plugin_compat_test.dart — 插件不可加载原因的分类（2026-12-07）
 *
 * 背景（业主 2026-12-07 反馈）：在 Windows 上扫到 Linux 的 .clap 时，
 * 列表角标写「32 位不兼容」、顶部横幅写「非当前系统可执行」。两句话都
 * 不是事实——插件的位数没错，只是平台不同。
 *
 * 本测试钉住三件事：
 *   1. 外来平台与 32 位是两种独立原因，不得互相顶替；
 *   2. 跨平台条目的 is64Bit 保持 true（读不出位数 ≠ 32 位，B2 的教训）；
 *   3. binaryPlatform 能经 JSON 往返，缓存与 IPC 不失真。
 */

import 'package:flutter_test/flutter_test.dart';

import 'package:auradsp_app/core/plugins/plugin_models.dart';
import 'package:auradsp_app/platform/platform_profile.dart';

/// 构造一个与当前宿主不同平台的标识（不依赖测试机是 Windows 还是 Linux）。
String _foreignPlatformTag() {
  final host = PlatformProfile.os == 'android' ? 'linux' : PlatformProfile.os;
  return host == 'windows' ? 'linux' : 'windows';
}

PluginMetadata _meta({
  bool isCompatible = true,
  bool is64Bit = true,
  String errorMessage = '',
  String binaryPlatform = '',
  String binaryArch = '',
}) {
  return PluginMetadata(
    id: 'test.plugin',
    name: 'Test Plugin',
    format: PluginFormat.clap,
    path: '/plugins/test.clap',
    isCompatible: isCompatible,
    is64Bit: is64Bit,
    errorMessage: errorMessage,
    binaryPlatform: binaryPlatform,
    binaryArch: binaryArch,
  );
}

void main() {
  group('跨平台插件：原因必须是「平台」而不是「32 位」', () {
    test('外来平台 + 位数未知 → foreignPlatform，且不谎报 32 位', () {
      final m = _meta(
        isCompatible: false,
        is64Bit: true, // 引擎对跨平台条目不置 false
        binaryPlatform: _foreignPlatformTag(),
      );
      expect(m.isForeignPlatform, isTrue);
      expect(m.compatIssue, PluginCompatIssue.foreignPlatform);
      expect(m.isSupported, isFalse);
      // 关键：不能因为「读不出位数」就把它标成 32 位角标。
      expect(m.is64Bit, isTrue);
    });

    test('同平台但被标记不可用 → 不是外来平台', () {
      final host = PlatformProfile.os == 'android'
          ? 'linux'
          : PlatformProfile.os;
      final m = _meta(isCompatible: false, is64Bit: true, binaryPlatform: host);
      expect(m.isForeignPlatform, isFalse);
      expect(m.compatIssue, PluginCompatIssue.unreadable);
    });

    test('空 binaryPlatform（旧数据 / IPC 深扫）不误判为外来平台', () {
      final m = _meta(isCompatible: false, is64Bit: true);
      expect(m.isForeignPlatform, isFalse);
      expect(m.compatIssue, PluginCompatIssue.unreadable);
    });

    test('Android 按 linux 口径比较（插件同样是 ELF）', () {
      // 直接构造判定所需的最小事实：Android 宿主 + linux 二进制。
      // 非 Android 测试机上该条目不成立，显式 skip 而不是伪造环境。
      final m = _meta(isCompatible: true, binaryPlatform: 'linux');
      expect(m.isForeignPlatform, isFalse);
    },
        skip: PlatformProfile.os == 'android'
            ? false
            : 'Android 宿主口径仅在 Android 测试机成立');
  });

  group('32 位插件仍是独立原因', () {
    test('明确 32 位不会被说成「平台不兼容」', () {
      final m = _meta(isCompatible: false, is64Bit: false);
      expect(m.isForeignPlatform, isFalse);
      // Windows/Linux 具备位桥：isCompatible=false 表示位桥缺失，条目仍可点
      // （点击后由 PluginManager 给出「需要 plugin_host_x86」的精确原因）；
      // 其它平台没有位桥，32 位插件直接判为不可加载。
      if (PlatformProfile.isWindows || PlatformProfile.isLinux) {
        expect(m.isSupported, isTrue);
        expect(m.compatIssue, PluginCompatIssue.none);
      } else {
        expect(m.isSupported, isFalse);
        expect(m.compatIssue, PluginCompatIssue.bit32);
      }
    });

    test('可加载条目没有不兼容原因', () {
      final m = _meta();
      expect(m.compatIssue, PluginCompatIssue.none);
      expect(m.isSupported, isTrue);
    });
  });

  group('架构不兼容（PLG-57）', () {
    test('ARM64 插件在非 ARM64 宿主上归为 archUnsupported，不谎报 32 位', () {
      final m = _meta(
        isCompatible: false,
        is64Bit: true,
        binaryArch: 'arm64',
        errorMessage: 'ARM64 插件需要 ARM64 宿主：当前系统无法运行 ARM64 宿主',
      );
      expect(m.isForeignPlatform, isFalse);
      expect(m.isSupported, isFalse);
      expect(m.compatIssue, PluginCompatIssue.archUnsupported);
      expect(m.is64Bit, isTrue);
    });

    test('x64 插件在缺少 x64 宿主的 ARM64 宿主上归为 archUnsupported', () {
      final m = _meta(
        isCompatible: false,
        is64Bit: true,
        binaryArch: 'x64',
      );
      expect(m.compatIssue, PluginCompatIssue.archUnsupported);
    });

    test('可加载的 ARM64 插件没有不兼容原因', () {
      final m = _meta(isCompatible: true, binaryArch: 'arm64');
      expect(m.compatIssue, PluginCompatIssue.none);
      expect(m.isSupported, isTrue);
    });
  });

  group('序列化', () {
    test('binaryPlatform 经 JSON 往返保留', () {
      final m = _meta(
        isCompatible: false,
        binaryPlatform: _foreignPlatformTag(),
      );
      final round = PluginMetadata.fromJson(m.toJson());
      expect(round.binaryPlatform, m.binaryPlatform);
      expect(round.isForeignPlatform, isTrue);
      expect(round.compatIssue, PluginCompatIssue.foreignPlatform);
    });

    test('旧缓存无 binaryPlatform 字段时按空串读入，不抛异常', () {
      final json = _meta().toJson()..remove('binaryPlatform');
      final round = PluginMetadata.fromJson(json);
      expect(round.binaryPlatform, '');
      expect(round.isForeignPlatform, isFalse);
    });

    test('binaryArch 经 JSON 往返保留', () {
      final m = _meta(isCompatible: false, binaryArch: 'arm64');
      final round = PluginMetadata.fromJson(m.toJson());
      expect(round.binaryArch, 'arm64');
      expect(round.compatIssue, PluginCompatIssue.archUnsupported);
    });

    test('旧缓存无 binaryArch 字段时按空串读入，不抛异常', () {
      final json = _meta().toJson()..remove('binaryArch');
      final round = PluginMetadata.fromJson(json);
      expect(round.binaryArch, '');
    });
  });
}
