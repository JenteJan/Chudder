// A connection that drops on the way is tried again.
//
// The http package reports a dropped socket as a ClientException ("Connection
// closed before full header was received"), not an IOException, and the
// request interceptor only retried the latter: one drop as the app started
// left Home empty until it was restarted.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/user_provider.dart';

import 'dpad/dpad_fakes.dart';

final _interceptor = Provider((ref) => JellyRequest(ref));

Future<(Response<dynamic>?, Object?, int)> _send(String method, {int drops = 1, Object? error}) async {
  var calls = 0;
  final client = MockClient((request) async {
    calls++;
    if (calls <= drops) {
      throw error ?? http.ClientException('Connection closed before full header was received', request.url);
    }
    return http.Response('{}', 200);
  });
  final container = ProviderContainer(overrides: [
    userProvider.overrideWith(AdminUser.new),
    serverUrlProvider.overrideWith((ref) => 'https://server.example'),
  ]);
  addTearDown(container.dispose);
  final chopper = ChopperClient(
    baseUrl: Uri.parse('https://server.example'),
    client: client,
    interceptors: [container.read(_interceptor)],
  );
  try {
    final request = Request(method, Uri.parse('/Items'), Uri.parse('https://server.example'));
    final response = await chopper.send<dynamic, dynamic>(request);
    return (response, null, calls);
  } catch (error) {
    return (null, error, calls);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The connectivity notifier the interceptor reads asks the platform.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity'),
    (call) async => ['wifi'],
  );

  test('a GET whose connection dropped is sent again', () async {
    final (response, error, calls) = await _send('GET');
    expect(error, isNull);
    expect(response?.statusCode, 200);
    expect(calls, 2);
  });

  test('a POST whose connection dropped is not sent twice', () async {
    final (_, error, calls) = await _send('POST');
    expect(error, isA<http.ClientException>());
    expect(calls, 1);
  });

  test('a GET that waited out its limit is not sent again', () async {
    final (_, error, calls) = await _send('GET', error: TimeoutException('No answer from the server'));
    expect(error, isA<TimeoutException>());
    expect(calls, 1);
  });
}
