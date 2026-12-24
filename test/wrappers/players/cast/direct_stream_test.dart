import 'dart:io';

import 'package:chudder/wrappers/players/cast/direct_stream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<String?> direct(String url, [List<String> found = const []]) => directStreamUrl(
    url,
    lookup: (host) async =>
        found.isEmpty ? throw const SocketException('unknown') : [for (final a in found) InternetAddress(a)],
  );

  test('the sign-in stays off the address, however it is written', () async {
    for (final key in ['ApiKey', 'api_key', 'APIKEY', 'X-Emby-Token']) {
      final url = await direct('http://192.168.1.5:8096/Videos/a/stream.mkv?static=true&$key=secret&Tag=b');
      expect(url, 'http://192.168.1.5:8096/Videos/a/stream.mkv?static=true&Tag=b');
    }
    expect(await direct('https://me:secret@media.example.org/a.mkv', ['203.0.113.4']), isNull);
  });

  test('a server at home or on the internet can be reached', () async {
    expect(await direct('http://192.168.1.5:8096/a.mkv'), isNotNull);
    expect(await direct('https://media.example.org/a.mkv', ['203.0.113.4']), isNotNull);
    expect(await direct('https://media.example.org/a.mkv', ['192.168.1.5']), isNotNull);
  });

  test('one behind Tailscale or known only here cannot', () async {
    expect(await direct('http://100.101.102.103:8096/a.mkv'), isNull);
    expect(await direct('http://[fd7a:115c:a1e0::1]:8096/a.mkv'), isNull);
    expect(await direct('https://media.example.org/a.mkv', ['100.64.0.9']), isNull);
    for (final host in ['nas', 'nas.local', 'nas.tail1234.ts.net', 'localhost', '127.0.0.1', '169.254.3.4']) {
      expect(await direct('http://$host:8096/a.mkv', ['192.168.1.5']), isNull, reason: host);
    }
    expect(await direct('http://100.128.0.1/a.mkv'), isNotNull, reason: 'outside the range of Tailscale');
  });

  test('a name that is not found is left to this device', () async {
    expect(await direct('https://media.example.org/a.mkv'), isNull);
  });
}
