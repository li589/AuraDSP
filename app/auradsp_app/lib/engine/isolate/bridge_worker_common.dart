// bridge_worker_common.dart — 控制/桥插件 worker 共用的桥 DLL 加载辅助。
import '../audio_abridge.dart';
import '../audio_vaio_bridge.dart';
import '../audio_vbridge.dart';
import '../bridge_manager.dart';

AudioBridgeCommon openBridgeAtPath(String id, String path) {
  switch (id) {
    case 'vm':
      return AuraVmBridge.openPath(path);
    case 'asio':
      return AuraAsioBridge.openPath(path);
    case 'vaio':
      return AuraVaioBridge.openPath(path);
    default:
      throw StateError('unknown bridge: $id');
  }
}

List<BridgeDesc> bridgeDescs(Map<String, String> bridgePaths) {
  if (bridgePaths.isEmpty) return builtinBridgeDescs();
  return [
    for (final d in builtinBridgeDescs())
      if (bridgePaths.containsKey(d.id))
        BridgeDesc(
          id: d.id,
          displayName: d.displayName,
          dllName: d.dllName,
          envVar: d.envVar,
          prefix: d.prefix,
          load: () => openBridgeAtPath(d.id, bridgePaths[d.id]!),
        )
      else
        d,
  ];
}
