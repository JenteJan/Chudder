// A second copy of the app on one computer goes by a device id of its own;
// the first keeps the stored one.

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/credentials_model.dart';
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
}
