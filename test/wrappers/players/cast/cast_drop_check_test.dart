import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/cast_drop_check.dart';

void main() {
  test('a device that is there, and one that went, are told apart', () async {
    const now = [Duration.zero, Duration.zero];
    final there = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    expect(await checkAfterDrop('127.0.0.1', port: there.port, pauses: now), [true, true]);
    final port = there.port;
    await there.close();
    expect(await checkAfterDrop('127.0.0.1', port: port, pauses: now), [false, false]);
  });
}
