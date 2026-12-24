// Through the Cast SDK the position between two answers of the receiver is
// only counted on, so it is asked where it is while it plays.
import 'dart:async';

import 'package:clock/clock.dart' as time;
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/cast/awake_timer.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link_sdk.dart';
import 'package:chudder/wrappers/players/jellyfin_cast_channel.dart';

const _channel = MethodChannel('uk.jentejan.chudder/cast');
const _media = MethodChannel('com.felnanuke.google_cast.remote_media_client');

/// The phone's side of the SDK: what the receiver said last, counted on.
class _Sdk {
  _Sdk(this.messenger, {bool throughApp = true}) {
    messenger.setMockMethodCallHandler(_media, (_) async => null);
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'askMediaStatus') {
        asks++;
        if (answers) Timer(const Duration(milliseconds: 300), _hear);
      }
      return null;
    });
    JellyfinCastChannel.instance.watchMedia(true);
    link = SdkCastMediaLink(
      GoogleCastDevice(
        deviceID: 'tv',
        friendlyName: 'TV',
        modelName: null,
        statusText: null,
        deviceVersion: '1',
        isOnLocalNetwork: true,
        category: '',
        uniqueID: 'tv',
      ),
      androidStatus: true,
    );
    link.status.listen((status) {
      if (watch.stands(status.position!)) stoodStillAt ??= time.clock.now();
    });
    link.load(CastMediaLoad(url: 'film', contentType: 'video/mp4', title: 'Film', throughApp: throughApp));
    _movedAt = time.clock.now();
    _hear();
    _progress = Timer.periodic(const Duration(milliseconds: 500), (_) => _tell());
  }

  final TestDefaultBinaryMessenger messenger;
  late final SdkCastMediaLink link;
  late final Timer _progress;
  final watch = StandstillWatch(const Duration(seconds: 10));
  DateTime? stoodStillAt;
  int asks = 0;
  bool answers = true;
  int state = 2;

  Duration _where = Duration.zero;
  late DateTime _movedAt;
  bool _stuck = false;
  late Duration _heard;
  late DateTime _heardAt;

  Duration get _position => _stuck ? _where : _where + time.clock.now().difference(_movedAt);

  void sticks() {
    _where = _position;
    _stuck = true;
  }

  void _hear() {
    _heard = _position;
    _heardAt = time.clock.now();
  }

  void _tell() {
    final event = {
      'contentId': '1 film',
      'playerState': state,
      'idleReason': 0,
      'position': (_heard + time.clock.now().difference(_heardAt)).inMilliseconds,
      'duration': 0,
      'picture': true,
    };
    messenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(MethodCall('onMediaStatus', event)),
      (_) {},
    );
  }

  void end() {
    _progress.cancel();
    messenger.setMockMethodCallHandler(_media, null);
    messenger.setMockMethodCallHandler(_channel, null);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void run(void Function(FakeAsync async, _Sdk sdk) body, {bool throughApp = true}) => fakeAsync((async) {
    final sdk = _Sdk(binding.defaultBinaryMessenger, throughApp: throughApp);
    try {
      body(async, sdk);
    } finally {
      sdk.end();
    }
  });

  void lifecycle(AppLifecycleState state) => binding.handleAppLifecycleStateChanged(state);
  tearDown(() => lifecycle(AppLifecycleState.resumed));

  test('a picture that stands still while the SDK counts on is noticed', () {
    run((async, sdk) {
      async.elapse(const Duration(minutes: 10));
      expect(sdk.stoodStillAt, isNull);
      expect(sdk.asks, inInclusiveRange(100, 121));
      sdk.sticks();
      final since = time.clock.now();
      async.elapse(const Duration(seconds: 40));
      expect(sdk.stoodStillAt, isNotNull);
      expect(sdk.stoodStillAt!.difference(since), lessThan(const Duration(seconds: 30)));
    });
  });

  test('a film whose answers get lost is not taken for one that stands still', () {
    run((async, sdk) {
      sdk.answers = false;
      async.elapse(const Duration(minutes: 5));
      expect(sdk.stoodStillAt, isNull);
    });
  });

  test('a paused film is not asked about', () {
    run((async, sdk) {
      sdk.state = 3;
      async.elapse(const Duration(minutes: 5));
      expect(sdk.asks, 0);
    });
  });

  test('in the background it is asked only when the film goes through the app', () {
    lifecycle(AppLifecycleState.paused);
    run((async, sdk) {
      async.elapse(const Duration(minutes: 1));
      expect(sdk.asks, greaterThan(5));
    });
    run(throughApp: false, (async, sdk) {
      async.elapse(const Duration(minutes: 1));
      expect(sdk.asks, 0);
      lifecycle(AppLifecycleState.resumed);
      async.elapse(const Duration(seconds: 1));
      expect(sdk.asks, 1);
    });
  });
}
