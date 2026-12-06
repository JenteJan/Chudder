// A second copy of the app on one computer goes by a device id of its own;
// the first keeps the stored one.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/providers/crash_log_provider.dart';
import 'package:chudder/util/instance_slot.dart';

void main() {
  tearDown(() => instanceSlot = 0);

  test('the first copy keeps the stored id, the second gets its own', () {
    final credentials = CredentialsModel.internal(deviceId: 'abc');
    expect(credentials.serverDeviceId, 'abc');
    instanceSlot = 1;
    expect(credentials.serverDeviceId, 'abc-2');
    instanceSlot = 2;
    expect(credentials.serverDeviceId, 'abc-3');
  });

  test('no stored id stays empty', () {
    instanceSlot = 1;
    expect(CredentialsModel.internal().serverDeviceId, '');
  });

  // Copies share cast_log.txt: every line says which copy wrote it.
  test('a log line names the copy and process that wrote it', () {
    instanceSlot = 1;
    final line = CrashLogNotifier.castLogLine(
      LogRecord(Level.INFO, 'SyncPlay: Joining group', 'SyncPlay'),
      instance: instanceLogTag,
    );
    expect(line, contains('[copy 2 pid $pid] [INFO] SyncPlay: SyncPlay: Joining group'));
  });

  test('without a tag the line reads as before', () {
    final line = CrashLogNotifier.castLogLine(LogRecord(Level.WARNING, 'x', 'Cast'));
    expect(line, endsWith(' [WARNING] Cast: x'));
  });
}
