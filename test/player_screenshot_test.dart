// The player's screenshot keys: the picture lands in the download folder,
// also the first time, the one without subtitles leaves the subtitle alone,
// and where there is no picture to save the keys do nothing.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/video_player_screenshot_indicator.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/base_player.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

import 'package:media_kit/media_kit.dart' as mpv;

class _Mpv implements mpv.Player {
  final withSubtitles = <bool>[];

  @override
  Future<Uint8List?> screenshot({String? format = 'image/jpeg', bool includeLibassSubtitles = false}) async {
    withSubtitles.add(includeLibassSubtitles);
    return Uint8List.fromList([1, 2, 3]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Controls extends MediaControlsWrapper {
  _Controls({required super.ref, required this.casting});

  final bool casting;

  @override
  bool get isCasting => casting;
}

class _Player extends VideoPlayerNotifier {
  _Player(super.ref, BasePlayer player, bool casting) {
    state = _Controls(ref: ref, casting: casting)..debugPlayer = player;
  }
}

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('screenshots'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<_Mpv> pump(WidgetTester tester, {bool chosen = true, bool casting = false}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final player = _Mpv();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          videoPlayerProvider.overrideWith((ref) => _Player(ref, LibMPV()..debugMpv = player, casting)),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: VideoPlayerScreenshotIndicator()),
        ),
      ),
    );
    if (chosen) {
      final settings = ProviderScope.containerOf(
        tester.element(find.byType(VideoPlayerScreenshotIndicator)),
      ).read(clientSettingsProvider.notifier);
      settings.state = settings.state.copyWith(syncPath: '${folder.path}/downloads');
    }
    return player;
  }

  /// The disk answers outside the test's clock.
  Future<void> press(WidgetTester tester, LogicalKeyboardKey modifier, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(modifier);
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
      await tester.pump(const Duration(milliseconds: 4));
    }
  }

  List<String> saved() =>
      [for (final file in folder.listSync(recursive: true).whereType<File>()) file.uri.pathSegments.last]..sort();

  testWidgets('the folder is made for the first one', (tester) async {
    final player = await pump(tester);
    await press(tester, LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.keyS);
    expect(saved(), ['001.png']);
    expect(find.text('Screenshot saved!'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyG);
    expect(saved(), ['001.png', '002.png']);
    expect(player.withSubtitles, [true, false]);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('without a download folder it says that one is needed', (tester) async {
    final player = await pump(tester, chosen: false);
    await press(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyG);
    expect(player.withSubtitles, isEmpty);
    expect(find.textContaining('Choose a download folder'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('while casting the picture is elsewhere: nothing happens', (tester) async {
    final player = await pump(tester, casting: true);
    await press(tester, LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.keyG);
    expect(player.withSubtitles, isEmpty);
    expect(saved(), isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });
}
