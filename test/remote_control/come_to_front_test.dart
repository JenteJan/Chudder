// A film sent to a television with another app on the screen: Chudder comes to
// the front before it starts. A phone never does, and a television that may
// not, or that is slow about it, plays all the same.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/providers/remote_control/remote_commands.dart';
import 'package:chudder/providers/remote_control/remote_control_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/services/app_foreground.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

class _Socket extends JellyfinWebSocketController {
  @override
  WebSocketConnectionState build() => WebSocketConnectionState.disconnected;
  @override
  Stream<WebSocketConnectionState> get connectionState => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get messages => const Stream.empty();
  @override
  WebSocketConnectionState get currentState => WebSocketConnectionState.disconnected;
}

const _play = RemotePlay(mode: RemotePlayMode.now, itemIds: ['a']);

void main() {
  final log = <String>[];

  /// What the system answers to 'bring', and whether the app then gets there.
  Future<void> start(WidgetTester tester, {required bool television, bool behind = true, bool may = true, bool arrives = true}) async {
    log.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    leanBackMode = television;
    addTearDown(() => leanBackMode = false);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    if (behind) {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        binding.handleAppLifecycleStateChanged(state);
      }
    }
    binding.defaultBinaryMessenger.setMockMethodCallHandler(AppForeground.channel, (call) async {
      log.add(call.method);
      if (may && arrives) {
        scheduleMicrotask(() {
          for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
            binding.handleAppLifecycleStateChanged(state);
          }
        });
      }
      return may;
    });
    addTearDown(() => binding.defaultBinaryMessenger.setMockMethodCallHandler(AppForeground.channel, null));
    final container = ProviderContainer(
      overrides: [
        jellyfinWebSocketControllerProvider.overrideWith(_Socket.new),
        // The player is not part of this.
        remoteVolumeTakenProvider.overrideWithValue(RemoteVolumeControl.adjustable),
      ],
    );
    addTearDown(container.dispose);
    final receiver = container.read(remoteControlProvider)
      ..attachRunner((play, {required queue, start}) async => log.add('play ${binding.lifecycleState?.name}'));
    unawaited(receiver.playNow(_play));
    await tester.idle();
    await tester.idle();
  }

  Future<void> end(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('a television comes to the front, then plays', (tester) async {
    await start(tester, television: true);
    expect(log, ['bring', 'play resumed']);
    await end(tester);
  });

  testWidgets('in front already, nothing is asked', (tester) async {
    await start(tester, television: true, behind: false);
    expect(log, ['play resumed']);
    await end(tester);
  });

  testWidgets('a phone is not taken over', (tester) async {
    await start(tester, television: false);
    expect(log, ['play paused']);
    await end(tester);
  });

  testWidgets('without the permission it plays at once, as before', (tester) async {
    await start(tester, television: true, may: false);
    expect(log, ['bring', 'play paused']);
    await end(tester);
  });

  testWidgets('never there, it plays after the wait', (tester) async {
    await start(tester, television: true, arrives: false);
    expect(log, ['bring']);
    await tester.pump(AppForeground.wait);
    await tester.idle();
    expect(log, ['bring', 'play paused']);
    await end(tester);
  });
}
