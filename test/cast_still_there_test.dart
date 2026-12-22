// A scan that misses a device does not take it off the list while it still
// answers at its address.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';

void main() {
  test('missed by the scan, but there', () async {
    final there = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final gone = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final gonePort = gone.port;
    await gone.close();
    addTearDown(there.close);
    expect(await stillReachable([('tv', there.port), ('away', gonePort)], (device) => ('127.0.0.1', device.$2)), [
      ('tv', there.port),
    ]);
    expect(await stillReachable(const <int>[], (_) => ('', 0)), isEmpty);
  });
}
