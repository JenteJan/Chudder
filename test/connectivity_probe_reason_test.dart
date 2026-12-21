import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:http/http.dart' as http;

import 'package:chudder/providers/api_provider.dart';

void main() {
  test('a failed probe says why, without the address', () {
    expect(probeFailureReason(TimeoutException('x', const Duration(seconds: 5))), 'timed out');
    expect(
      probeFailureReason(const SocketException('Failed host lookup: secret.example', osError: OSError('', 8))),
      'socket error 8',
    );
    expect(probeFailureReason(const SocketException('Connection refused')), 'socket error');
    expect(probeFailureReason(const HandshakeException('bad cert')), 'TLS handshake failed');
    expect(probeFailureReason(http.ClientException('closed', Uri.parse('https://secret.example'))), 'connection closed');
    expect(probeFailureReason(const FormatException('<html>')), 'not a Jellyfin answer');
    for (final error in [
      const SocketException('Failed host lookup: secret.example'),
      http.ClientException('closed', Uri.parse('https://secret.example')),
    ]) {
      expect(probeFailureReason(error), isNot(contains('secret')));
    }
  });
}
