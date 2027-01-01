import 'dart:io';

import 'package:auradsp_app/core/vaio_reboot_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VaioRebootState persists and clears pending uptime marker', () {
    final dir = Directory.systemTemp.createTempSync('auradsp-vaio-reboot-');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(VaioRebootState.read(dir.path), isNull);
    VaioRebootState.write(dir.path, 123456);
    expect(VaioRebootState.read(dir.path), 123456);
    VaioRebootState.clear(dir.path);
    expect(VaioRebootState.read(dir.path), isNull);
    // Non-positive uptime is ignored: never leaves a stale marker behind.
    VaioRebootState.write(dir.path, 0);
    expect(VaioRebootState.read(dir.path), isNull);
  });
}
