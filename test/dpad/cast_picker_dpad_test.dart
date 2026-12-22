// The cast picker by remote: a connect that hangs can be cancelled, and the
// account's other Jellyfin apps are rows like any device - picked, and left
// playing, with the remote.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/settings/device_formats_dialog.dart';
import 'package:chudder/screens/video_player/components/cast_button.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/wrappers/players/dlna_discovery.dart';
import 'package:chudder/wrappers/players/jellyfin_session_target.dart';
import 'package:chudder/wrappers/players/remote_device.dart';

import 'dpad_walk.dart';

/// Stuck connecting to a television that doesn't answer.
class _ConnectingCast extends CastNotifier {
  _ConnectingCast(super.ref) {
    state = const CastState(status: CastConnectionStatus.connecting, connectedDeviceName: 'TV Living Room');
  }

  int cancels = 0;

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}

  @override
  void cancelConnect() {
    cancels++;
    state = state.copyWith(status: CastConnectionStatus.idle, error: null);
  }
}

final _tv = RemoteDevice.dlna(DlnaRenderer(
  id: 'tv',
  name: 'TV Living Room',
  avTransportControlUrl: Uri.parse('http://tv/control'),
  supportsVideo: true,
));

final _speaker = RemoteDevice.dlna(DlnaRenderer(
  id: 'speaker',
  name: 'Kitchen',
  avTransportControlUrl: Uri.parse('http://speaker/control'),
  supportsVideo: true,
));

final _pc = RemoteDevice.jellyfinSession(const JellyfinSessionTarget(
  sessionId: 'session-pc',
  deviceId: 'pc',
  deviceName: 'Study PC',
  client: 'Chudder',
  playableMediaTypes: {'Video'},
));

final _browser = RemoteDevice.jellyfinSession(const JellyfinSessionTarget(
  sessionId: 'session-web',
  deviceId: 'web',
  deviceName: 'Firefox',
  client: 'Jellyfin Web',
  playableMediaTypes: {'Video'},
  nowPlaying: 'Sintel',
));

/// The devices found, and every connect asked for.
class _FoundCast extends CastNotifier {
  _FoundCast(super.ref, CastState initial) {
    state = initial;
  }

  final connects = <String>[];

  @override
  Future<void> showTelevisions() async => connects.add('list');

  @override
  void cancelConnect() => connects.add('cancel');

  @override
  Future<void> discover({Duration timeout = const Duration(seconds: 5)}) async {}

  @override
  Future<void> leave() async {
    connects.add('left');
    state = CastState(devices: state.devices);
  }

  @override
  Future<void> connect(RemoteDevice device) async {
    connects.add(device.id);
    state = CastState(
      devices: state.devices,
      status: CastConnectionStatus.connected,
      connectedDeviceId: device.id,
      connectedDeviceName: device.name,
      canLeavePlaying: true,
    );
  }
}

void main() {
  testWidgets('AirPlay: the TV list opens again, another TV can be chosen, closing gives up', (tester) async {
    late _FoundCast cast;
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        castProvider.overrideWith((ref) => cast = _FoundCast(
              ref,
              CastState(
                devices: [RemoteDevice.airplay(), _tv],
                status: CastConnectionStatus.connecting,
                connectedDeviceName: 'AirPlay',
                choosingTelevision: true,
              ),
            )),
      ],
    );
    Future<void> select(String row) async {
      focusNodeIn(find.widgetWithText(LookActionRow, row)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(find.text('Choose your TV in the AirPlay list'), findsOneWidget);
    await select('Show the TVs again');
    expect(cast.connects, ['list']);

    cast.state = CastState(
      devices: cast.state.devices,
      status: CastConnectionStatus.connected,
      connectedDeviceId: RemoteDevice.airplay().id,
      connectedDeviceName: 'AirPlay',
    );
    await tester.pumpAndSettle();
    await select('Choose another TV');
    expect(cast.connects, ['list', 'list']);

    cast.state = const CastState(status: CastConnectionStatus.connecting, choosingTelevision: true);
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await tester.pumpAndSettle();
    expect(cast.connects, ['list', 'list', 'cancel']);
  });

  testWidgets('AirPlay on a Mac with nothing open says so and is no stop', (tester) async {
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        airPlayTelevisionFirstProvider.overrideWithValue(true),
        castProvider.overrideWith((ref) => _FoundCast(ref, CastState(devices: [RemoteDevice.airplay(), _tv]))),
      ],
    );
    final row = find.widgetWithText(LookActionRow, 'AirPlay');
    expect(find.text('Start a film first, then choose your TV here'), findsOneWidget);
    expect(tester.widget<LookActionRow>(row).onTap, isNull);
  });

  testWidgets('what each device plays opens from the picker, on the device cast to, and goes back to it',
      (tester) async {
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        castProvider.overrideWith((ref) => _FoundCast(
              ref,
              CastState(
                devices: [_pc, _speaker, _tv],
                status: CastConnectionStatus.connected,
                connectedDeviceId: _tv.id,
                connectedDeviceName: _tv.name,
              ),
            )),
      ],
    );
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));

    focusNodeIn(find.widgetWithText(LookButton, 'Change transcode behaviour of devices')).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final page = find.byType(DeviceFormatsView);
    expect(page, findsOneWidget);
    expect(find.descendant(of: page, matching: find.text('TV Living Room')), findsOneWidget);

    Navigator.of(tester.element(page)).pop();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(focusNodeIn(find.widgetWithText(LookButton, 'Change transcode behaviour of devices')).hasFocus, isTrue);
  });

  testWidgets('other Jellyfin apps: rows like any device, picked with select, and "Play on…" hears of it',
      (tester) async {
    late _FoundCast cast;
    var picked = 0;
    await openDpad(
      tester,
      // As "Play on…" opens it.
      (context) => showCastPicker(context, context as WidgetRef, onPicked: () => picked++),
      overrides: [
        castProvider.overrideWith((ref) => cast = _FoundCast(ref, CastState(devices: [_tv, _pc, _browser]))),
      ],
    );
    expect(find.text('Study PC'), findsOneWidget);
    expect(find.text('Chudder'), findsOneWidget);
    expect(find.text('Jellyfin Web · playing Sintel'), findsOneWidget);

    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(BottomSheet));

    final pcRow = find.widgetWithText(LookActionRow, 'Study PC');
    focusNodeIn(pcRow).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(cast.connects, ['session:pc']);
    expect(find.byType(BottomSheet), findsNothing, reason: 'the sheet goes once it is connected');
    expect(picked, 1);
  });

  testWidgets('left playing from the remote\'s page: the page goes with it, nothing plays here', (tester) async {
    late _FoundCast cast;
    await pumpDpad(
      tester,
      overrides: [
        castProvider.overrideWith((ref) => cast = _FoundCast(
              ref,
              CastState(
                devices: [_pc],
                status: CastConnectionStatus.connected,
                connectedDeviceId: _pc.id,
                connectedDeviceName: 'Study PC',
                canLeavePlaying: true,
              ),
            )),
      ],
      child: const SizedBox.expand(),
    );
    final root = tester.element(find.byType(SizedBox).first);
    final container = ProviderScope.containerOf(root);
    // The remote's page, open as the player's route.
    container.read(isVideoPlayerRouteOpenProvider.notifier).state = true;
    unawaited(Navigator.of(root, rootNavigator: true).push(MaterialPageRoute<void>(
      builder: (context) => PopScope(
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) container.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
        },
        child: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => showCastPicker(context, ref), child: const Text('remote page')),
            ),
          ),
        ),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('remote page'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(LookActionRow, 'Keep playing on Study PC'));
    await tester.pumpAndSettle();
    expect(cast.connects, ['left']);
    expect(find.text('remote page'), findsNothing);
    expect(container.read(isVideoPlayerRouteOpenProvider), isFalse);
  });

  testWidgets('connected to another Jellyfin app: stop and leave it playing, by name, both reached', (tester) async {
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        castProvider.overrideWith((ref) => _FoundCast(
              ref,
              CastState(
                devices: [_tv, _pc],
                status: CastConnectionStatus.connected,
                connectedDeviceId: _pc.id,
                connectedDeviceName: 'Study PC',
                canLeavePlaying: true,
              ),
            )),
      ],
    );
    expect(find.text('Keep playing on Study PC'), findsOneWidget);
    expect(find.text('Disconnects this device; Study PC plays on by itself.'), findsOneWidget);

    final walk = await walkDpad(tester);
    walk.expectStartsInside(find.widgetWithText(LookActionRow, 'Stop casting'));
    walk.expectAllReachable(within: find.byType(BottomSheet));
  });

  testWidgets('connecting: the remote lands on Cancel and select stops the wait', (tester) async {
    late _ConnectingCast cast;
    await openDpad(
      tester,
      (context) => showCastPicker(context, context as WidgetRef),
      overrides: [
        castProvider.overrideWith((ref) => cast = _ConnectingCast(ref)),
      ],
    );
    expect(find.text('Connecting to TV Living Room…'), findsOneWidget);

    final walk = await walkDpad(tester);
    final cancelButton = find.widgetWithText(LookButton, 'Cancel');
    walk.expectStartsInside(cancelButton);
    walk.expectAllReachable(within: find.byType(BottomSheet));

    // The walk wandered off; back on Cancel, as on opening.
    focusNodeIn(cancelButton).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 300));
    expect(cast.cancels, 1);
    expect(find.text('Cancel'), findsNothing);
    expect(find.textContaining('Connecting'), findsNothing);
  });
}
