// The settings that came back (buffer size, library page size, the image
// cache per kind, mouse drag) by remote, and what a television leaves out:
// casting, the floating window, poster zoom, the cast address, file pickers,
// links and downloads - all still there on a desktop. And what fits only
// some devices: a computer's sound device, previews where a card can be
// hovered or focused.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/settings/keyboard_layout_style.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_advanced.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_continue.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_download.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_image_cache.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_visual.dart';
import 'package:chudder/screens/settings/client_settings_page.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/shared/file_picker.dart';
import 'package:chudder/screens/shared/media/external_links_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/external_links.dart';
import 'package:chudder/wrappers/players/audio_output.dart';
import 'package:chudder/wrappers/players/cast/cast_media_link.dart';
import 'package:chudder/wrappers/players/cast/jellyfin_cast_protocol.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';
import 'package:chudder/wrappers/players/display_hdr.dart';
import 'package:chudder/wrappers/players/mpv_renderer.dart';
import 'package:chudder/wrappers/players/video_output_plan.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

final _english = lookupAppLocalizations(const Locale('en'));

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

/// A user the server lets download.
class _Downloader extends AdminUser {
  @override
  AccountModel? build() => super.build()!.copyWith(
    policy: const UserPolicy(
      isAdministrator: true,
      enableContentDownloading: true,
      authenticationProviderId: '',
      passwordResetProviderId: '',
    ),
  );
}

class _NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  _NoSync() : super(SyncSettingsModel());

  @override
  String? get savePath => null;

  @override
  Future<int> get directorySize async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    // The fakes' player, with a user of our own.
    ...playerFakes.skip(1),
    userProvider.overrideWith(_Downloader.new),
    syncProvider.overrideWith((ref) => _NoSync()),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
  ];
}

late WidgetRef _ref;

/// [build]'s rows in a list; with a mouse in hand when [pointer], as a phone
/// in hand when [phone].
Future<void> _rows(
  WidgetTester tester,
  List<Widget> Function(BuildContext, WidgetRef) build, {
  bool pointer = false,
  bool phone = false,
  PadSource? pad,
}) async {
  await pumpDpad(
    tester,
    overrides: await _overrides(),
    child: Builder(
      builder: (context) => AdaptiveLayout(
        data: phone
            ? dpadLayout(tvSize).copyWith(inputDevice: InputDevice.touch, television: false, padSource: pad)
            : pointer
            ? dpadLayout(tvSize).copyWith(inputDevice: InputDevice.pointer, television: false, isDesktop: true)
            : dpadLayout(tvSize),
        child: Material(
          child: Consumer(
            builder: (context, ref, _) {
              _ref = ref;
              return ListView(children: build(context, ref));
            },
          ),
        ),
      ),
    ),
  );
}

/// Every text and group heading on the page, scrolled through from top to
/// bottom: a long list builds only what is near the screen.
Future<Set<String>> _everything(WidgetTester tester) async {
  final scrollable = find.byType(Scrollable).first;
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await tester.pumpAndSettle();
  final seen = <String>{};
  while (true) {
    for (final widget in tester.widgetList(find.byType(Text))) {
      final data = (widget as Text).data;
      if (data != null) seen.add(data);
    }
    for (final widget in tester.widgetList(find.byType(SettingsLabelDivider))) {
      seen.add((widget as SettingsLabelDivider).label);
    }
    if (position.pixels >= position.maxScrollExtent) return seen;
    position.jumpTo((position.pixels + 400).clamp(0, position.maxScrollExtent));
    await tester.pumpAndSettle();
  }
}

/// The player settings; on mpv unless [mpv] is false, as switching a
/// television to it would start mpv, which a test cannot.
Future<ProviderContainer> _playerSettings(
  WidgetTester tester, {
  bool mpv = true,
  List<Override> more = const [],
}) async {
  await pumpDpad(tester, overrides: [...await _overrides(), ...more], child: const PlayerSettingsPage());
  final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
  if (mpv) {
    container.read(videoPlayerSettingsProvider.notifier).state = container
        .read(videoPlayerSettingsProvider)
        .copyWith(playerOptions: PlayerOptions.libMPV);
  }
  await tester.pumpAndSettle();
  return container;
}

/// Opens [label]'s choices by remote.
Future<void> _open(WidgetTester tester, String label) async {
  final rows = find.widgetWithText(SettingsListTile, label);
  // Not `.first` for the scroll: that fails on a row the list has yet to build.
  await tester.scrollUntilVisible(rows, 200, scrollable: find.byType(Scrollable).first);
  final row = rows.first;
  focusNodeIn(row).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// Picks [choice] from the open choices by remote.
Future<void> _pick(WidgetTester tester, String choice) async {
  Focus.of(tester.element(find.text(choice).last)).requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// The settings are saved a second after the last change.
Future<void> _saved(WidgetTester tester) => tester.pump(const Duration(seconds: 2));

void main() {
  tearDown(() => leanBackMode = false);

  testWidgets('the default video player row is in the player settings on a computer', (tester) async {
    await _playerSettings(tester);
    final row = find.widgetWithText(SettingsListTile, _english.defaultPlayerTitle);
    await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
    expect(row, findsOneWidget);
    // By remote: the row takes the selection and opens its dialog.
    await _open(tester, _english.defaultPlayerTitle);
    expect(find.text(_english.defaultPlayerWindowsSteps), findsOneWidget);
  }, variant: _windows);

  testWidgets('a number of downloads typed and left without Enter is kept', (tester) async {
    await _rows(tester, (context, ref) => buildClientSettingsDownload(context, ref, (_) {}), pointer: true);
    final field = find.descendant(of: find.byType(IntInputField), matching: find.byType(EditableText));
    await tester.scrollUntilVisible(field, 200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(field, '5');
    await tester.pumpAndSettle();
    expect(_ref.read(clientSettingsProvider).maxConcurrentDownloads, 5);
    await _saved(tester);
  }, variant: _windows);

  group('the settings that came back', () {
    testWidgets('mpv\'s buffer size is a drop-down of sizes', (tester) async {
      await _playerSettings(tester);
      final row = find.widgetWithText(SettingsListTileEnum, _english.settingsPlayerBufferSizeTitle);
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      expect(find.descendant(of: row, matching: find.text('32 MB')), findsOneWidget);
      await _open(tester, _english.settingsPlayerBufferSizeTitle);
      for (final size in ['16 MB', '64 MB', '128 MB', '256 MB']) {
        expect(find.text(size), findsOneWidget, reason: size);
      }
      // Seen, not chosen: a new buffer sets up mpv again, which a test cannot.
      final walk = await walkDpad(tester);
      walk.expectAllReachable(
        within: find.ancestor(of: find.text('256 MB'), matching: find.byType(ListView)).first,
      );
    }, variant: _windows);

    testWidgets('the library page size goes up to all at once', (tester) async {
      await _rows(tester, (context, ref) => buildClientSettingsVisual(context, ref));
      await _open(tester, _english.libraryPageSizeTitle);
      await _pick(tester, _english.libraryPageSizeAll);
      expect(_ref.read(clientSettingsProvider).libraryPageSize, 0);
      expect(
        find.descendant(
          of: find.widgetWithText(SettingsListTileEnum, _english.libraryPageSizeTitle),
          matching: find.text(_english.libraryPageSizeAll),
        ),
        findsOneWidget,
      );
      await _saved(tester);
    });

    testWidgets('each kind of picture has its own drop-down', (tester) async {
      await _rows(tester, buildClientSettingsImageCache);
      for (final label in [_english.imageCacheDiscover, _english.imageCachePhotos, _english.imageCacheChapters]) {
        expect(find.widgetWithText(SettingsListTileEnum, label), findsOneWidget, reason: label);
      }
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(ListView).first);
      // Seen, not chosen: choosing sets the real cache's clean-up going.
      await _open(tester, _english.imageCacheChapters);
      for (final policy in [
        _english.imageCachePolicyKeep,
        _english.imageCachePolicyDay,
        _english.imageCachePolicySession,
      ]) {
        expect(find.text(policy), findsWidgets, reason: policy);
      }
    });

    testWidgets('mouse drag with a mouse on a computer', (tester) async {
      await _rows(tester, buildClientSettingsControls, pointer: true);
      await tester.tap(find.widgetWithText(SettingsListTile, _english.mouseDragSupport));
      await tester.pumpAndSettle();
      expect(_ref.read(clientSettingsProvider).mouseDragSupport, isTrue);
      await _saved(tester);
    }, variant: _windows);

    testWidgets('no mouse drag by remote', (tester) async {
      await _rows(tester, buildClientSettingsControls);
      expect(find.text(_english.mouseDragSupport), findsNothing);
    }, variant: _windows);

    testWidgets('no mouse drag on a television, even with a mouse', (tester) async {
      leanBackMode = true;
      await _rows(tester, buildClientSettingsControls, pointer: true);
      expect(find.text(_english.mouseDragSupport), findsNothing);
    }, variant: _windows);
  });

  group('fitting the device', () {
    testWidgets('a television picks the on-screen keyboard\'s layout by remote', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced);
      expect(_ref.read(clientSettingsProvider).keyboardLayout, KeyboardLayoutStyle.alphabetical);
      await _open(tester, _english.keyboardLayoutTitle);
      await _pick(tester, _english.keyboardLayoutQwerty);
      expect(_ref.read(clientSettingsProvider).keyboardLayout, KeyboardLayoutStyle.qwerty);
      await _saved(tester);
    });

    testWidgets('no keyboard layout with the device keyboard', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced);
      expect(find.text(_english.keyboardLayoutTitle), findsOneWidget);
      _ref.read(clientSettingsProvider.notifier).useSystemIME(true);
      await tester.pumpAndSettle();
      expect(find.text(_english.keyboardLayoutTitle), findsNothing);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsOneWidget, reason: 'the switch back stays');
      await _saved(tester);
    });

    // A computer is steered by a controller as well, and keeps the keyboard's
    // settings with the mouse in hand.
    testWidgets('a computer offers the on-screen keyboard\'s settings with a mouse', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsOneWidget);
      expect(find.text(_english.keyboardLayoutTitle), findsOneWidget);
      expect(find.text(_english.keyboardWithArrowKeysTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(SettingsListTile, _english.keyboardWithArrowKeysTitle));
      await tester.pumpAndSettle();
      expect(_ref.read(clientSettingsProvider).keyboardWithArrowKeys, isTrue);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

    testWidgets('a Mac offers them too', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true);
      expect(find.text(_english.keyboardLayoutTitle), findsOneWidget);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsOneWidget);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a phone without a pad has none of them', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true, phone: true);
      expect(find.text(_english.keyboardLayoutTitle), findsNothing);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsNothing);
      expect(find.text(_english.keyboardWithArrowKeysTitle), findsNothing);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a phone a controller has been used on has them', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true, phone: true, pad: PadSource.controller);
      expect(find.text(_english.keyboardLayoutTitle), findsOneWidget);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsOneWidget);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a phone steered by a keyboard\'s arrows has none: it types', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true, phone: true, pad: PadSource.keyboard);
      expect(find.text(_english.keyboardLayoutTitle), findsNothing);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('an iPhone has none, even with a controller', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced, pointer: true, phone: true, pad: PadSource.controller);
      expect(find.text(_english.keyboardLayoutTitle), findsNothing);
      expect(find.text(_english.clientSettingsUseSystemIMETitle), findsNothing);
      await _saved(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a television has no arrow-keys choice: its remote opens the keys anyway', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced);
      expect(find.text(_english.keyboardWithArrowKeysTitle), findsNothing);
      await _saved(tester);
    });

    testWidgets('a computer picks its sound device from mpv\'s list, by remote', (tester) async {
      AudioOutputs.listed.value = audioOutputChoices(const [
        mpv.AudioDevice('wasapi/{speakers}', 'Speakers'),
        mpv.AudioDevice('wasapi/{headset}', 'Headset'),
      ]);
      addTearDown(() => AudioOutputs.listed.value = const []);
      final container = await _playerSettings(tester);
      final row = find.widgetWithText(SettingsListTileEnum, _english.audioOutputTitle);
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      expect(find.descendant(of: row, matching: find.text(_english.audioOutputAutomatic)), findsOneWidget);
      await _open(tester, _english.audioOutputTitle);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(
        within: find.ancestor(of: find.text('Headset'), matching: find.byType(ListView)).first,
      );
      await _pick(tester, 'Headset');
      expect(container.read(videoPlayerSettingsProvider).audioDevice, 'wasapi/{headset}');

      // Unplugged: automatic, which is what plays then. It stays the choice,
      // and shows again once it is back.
      AudioOutputs.listed.value = audioOutputChoices(const [mpv.AudioDevice('wasapi/{speakers}', 'Speakers')]);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text(_english.audioOutputAutomatic)), findsOneWidget);
      expect(container.read(videoPlayerSettingsProvider).audioDevice, 'wasapi/{headset}');
      AudioOutputs.listed.value = audioOutputChoices(const [mpv.AudioDevice('wasapi/{headset}', 'Headset')]);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('Headset')), findsOneWidget);
    }, variant: _windows);

    testWidgets('a Windows computer picks an upscaling quality by remote, Sharp until it does', (tester) async {
      final container = await _playerSettings(tester);
      final row = find.widgetWithText(SettingsListTileEnum, _english.upscalingTitle);
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      expect(find.descendant(of: row, matching: find.text(_english.upscalingSharp)), findsOneWidget);
      await _open(tester, _english.upscalingTitle);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(
        within: find.ancestor(of: find.text(_english.upscalingBest), matching: find.byType(ListView)).first,
      );
      await _pick(tester, _english.upscalingBest);
      expect(container.read(videoPlayerSettingsProvider).upscaling, VideoUpscaling.best);
      await _saved(tester);
    }, variant: _windows);

    testWidgets('a Windows computer whose engine shows HDR switches HDR films off by remote', (tester) async {
      addTearDown(() => DisplayHdr.enabled.value = true);
      final container = await _playerSettings(
        tester,
        more: [hdrSupportedProvider.overrideWith((ref) async => true)],
      );
      final row = find.widgetWithText(SettingsListTile, _english.hdrVideoTitle);
      await tester.scrollUntilVisible(row, 200, scrollable: find.byType(Scrollable).first);
      expect(container.read(videoPlayerSettingsProvider).hdrVideo, isTrue, reason: 'on until switched off');
      focusNodeIn(row).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(videoPlayerSettingsProvider).hdrVideo, isFalse);
      expect(DisplayHdr.enabled.value, isFalse, reason: 'a film playing follows at once');
      await _saved(tester);
      expect(
        (container.read(sharedPreferencesProvider).getString('videoPlayerSettings') ?? '').contains('"hdrVideo":false'),
        isTrue,
        reason: 'kept on this device',
      );
    }, variant: _windows);

    testWidgets('no HDR setting on an engine that cannot show HDR', (tester) async {
      await _playerSettings(tester, more: [hdrSupportedProvider.overrideWith((ref) async => false)]);
      expect((await _everything(tester)).contains(_english.hdrVideoTitle), isFalse);
    }, variant: _windows);

    testWidgets('a Mac whose video layer shows HDR has the HDR setting', (tester) async {
      await _playerSettings(tester, more: [hdrSupportedProvider.overrideWith((ref) async => true)]);
      expect((await _everything(tester)).contains(_english.hdrVideoTitle), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('Windows with hardware acceleration off offers nothing it cannot draw', (tester) async {
      final container = await _playerSettings(tester, more: [hdrSupportedProvider.overrideWith((ref) async => true)]);
      final onTheCard = [
        _english.playerSettingsDebandingTitle,
        _english.upscalingTitle,
        _english.hdrVideoTitle,
        _english.compatibilityRendererTitle,
      ];
      expect(await _everything(tester), containsAll(onTheCard));
      container.read(videoPlayerSettingsProvider.notifier).setHardwareAccel(false);
      await tester.pumpAndSettle();
      final left = await _everything(tester);
      for (final title in onTheCard) {
        expect(left, isNot(contains(title)));
      }
      expect(left, contains(_english.settingsPlayerNativeLibassAccelTitle));

      // Back on: mpv is made anew, and says what it draws with once it is up.
      addTearDown(() => mpvRendererInUse.value = null);
      mpvRendererInUse.value = 'sw';
      container.read(videoPlayerSettingsProvider.notifier).setHardwareAccel(true);
      await tester.pumpAndSettle();
      expect(await _everything(tester), isNot(contains(_english.upscalingTitle)));
      mpvRendererInUse.value = mpvGpuNext;
      await tester.pumpAndSettle();
      expect(await _everything(tester), containsAll(onTheCard));
      await _saved(tester);
    }, variant: _windows);

    for (final layer in [true, false]) {
      testWidgets('ambient blur, only where the picture is the app\'s to blur (layer: $layer)', (tester) async {
        await _playerSettings(
          tester,
          more: [videoOutputPlanProvider.overrideWith((ref) async => VideoOutputPlan(layer: layer))],
        );
        expect((await _everything(tester)).contains(_english.playerSettingsAmbientBlurTitle), !layer);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    for (final supported in [true, false]) {
      testWidgets('an Android phone has the HDR setting where its screen shows HDR ($supported)', (tester) async {
        await _playerSettings(tester, more: [hdrSupportedProvider.overrideWith((ref) async => supported)]);
        expect((await _everything(tester)).contains(_english.hdrVideoTitle), supported);
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    }

    testWidgets('no HDR setting on linux', (tester) async {
      await _playerSettings(tester, more: [hdrSupportedProvider.overrideWith((ref) async => true)]);
      expect((await _everything(tester)).contains(_english.hdrVideoTitle), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    for (final platform in [TargetPlatform.android, TargetPlatform.macOS, TargetPlatform.linux]) {
      testWidgets('no sharper scaling on ${platform.name}', (tester) async {
        await _playerSettings(tester);
        expect((await _everything(tester)).contains(_english.upscalingTitle), isFalse);
      }, variant: TargetPlatformVariant.only(platform));
    }

    testWidgets('no sound device choice on a phone', (tester) async {
      await _playerSettings(tester, mpv: false);
      expect((await _everything(tester)).contains(_english.audioOutputTitle), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
      testWidgets('card previews on ${platform.name}', (tester) async {
        await _rows(tester, buildClientSettingsContinue);
        expect(
          find.text(_english.settingsCardPreviewsTitle),
          platform == TargetPlatform.windows ? findsOneWidget : findsNothing,
        );
      }, variant: TargetPlatformVariant.only(platform));
    }
  });

  group('a field\'s row: one stop, the field, the whole row marked', () {
    /// The row [label] has one stop, its field's, and wears the mark while
    /// the field has the selection, the field no ring of its own.
    Future<void> expectFieldRow(WidgetTester tester, String label) async {
      final row = find.widgetWithText(SettingsListTile, label).first;
      final field = find.descendant(of: row, matching: find.byType(OutlinedTextField));
      final stops = [
        for (final node in FocusManager.instance.rootScope.descendants)
          if (node.canRequestFocus &&
              !node.skipTraversal &&
              node.context != null &&
              find.descendant(of: row, matching: find.byWidget(node.context!.widget)).evaluate().isNotEmpty)
            node,
      ];
      expect(stops, hasLength(1), reason: '$label: one stop, not the row and the field');
      expect(find.descendant(of: field, matching: find.byWidget(stops.single.context!.widget)), findsOneWidget,
          reason: '$label: the stop is the field');
      stops.single.requestFocus();
      await tester.pumpAndSettle();
      final frame = tester.widget<LookButton>(
        find.ancestor(of: field, matching: find.byWidgetPredicate((w) => w is LookButton && w.frame)).first,
      );
      expect(frame.forceFocused, isTrue, reason: '$label: the row wears the mark');
      final ring = tester.widgetList<FocusRing>(find.descendant(of: field, matching: find.byType(FocusRing)));
      expect(ring.any((ring) => ring.visible), isFalse, reason: "$label: no ring of the field's own");
    }

    testWidgets('the skip lengths in the player settings', (tester) async {
      final container = await _playerSettings(tester, mpv: false);
      // The account's own settings, which the skip lengths are.
      container.read(userProvider.notifier).userState = container.read(userProvider)!.copyWith(
        userSettings: UserSettings(),
      );
      await tester.pumpAndSettle();
      Finder rowOf(String label) => find.widgetWithText(SettingsListTile, label).first;
      Finder fieldOf(String label) => find.descendant(of: rowOf(label), matching: find.byType(OutlinedTextField));
      await tester.scrollUntilVisible(rowOf(_english.skipBackLength), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await expectFieldRow(tester, _english.skipBackLength);
      await expectFieldRow(tester, _english.skipForwardLength);
      // Down from one field lands in the next, and up comes back: no stop on
      // a row between them.
      await expectPress(
        tester,
        from: fieldOf(_english.skipBackLength),
        key: LogicalKeyboardKey.arrowDown,
        to: fieldOf(_english.skipForwardLength),
      );
      await expectPress(
        tester,
        from: fieldOf(_english.skipForwardLength),
        key: LogicalKeyboardKey.arrowUp,
        to: fieldOf(_english.skipBackLength),
      );
    });

    testWidgets('the cast address and the OMDb key on a computer, by remote', (tester) async {
      await _rows(tester, buildClientSettingsAdvanced);
      final cast = find.widgetWithText(SettingsListTile, _english.castServerUrlTitle).first;
      final omdb = find.widgetWithText(SettingsListTile, _english.settingsOmdbApiKeyTitle).first;
      await tester.scrollUntilVisible(omdb, 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await expectFieldRow(tester, _english.castServerUrlTitle);
      await expectFieldRow(tester, _english.settingsOmdbApiKeyTitle);
      // Walked from the cast address: both fields reached, nothing else in
      // their rows to reach.
      focusNodeIn(cast).requestFocus();
      await tester.pumpAndSettle();
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: cast);
      walk.expectAllReachable(within: omdb);
    }, variant: _windows);
  });

  testWidgets('Google\'s player for a Chromecast is reached and picked by remote', (tester) async {
    final container = await _playerSettings(tester);
    expect(container.read(clientSettingsProvider).castOriginalFiles, isFalse);
    expect(container.read(castReceiverAppIdProvider), jellyfinReceiverAppId);
    await _open(tester, _english.castReceiverTitle);
    await _pick(tester, _english.castReceiverOriginalFiles);
    await _saved(tester);
    expect(container.read(clientSettingsProvider).castOriginalFiles, isTrue);
    expect(container.read(castReceiverAppIdProvider), googleReceiverAppId);
    // And back, also with a server that does not list its receivers.
    await _open(tester, _english.castReceiverTitle);
    await _pick(tester, _english.castReceiverJellyfin('Stable'));
    await _saved(tester);
    expect(container.read(castReceiverAppIdProvider), jellyfinReceiverAppId);
  }, variant: _windows);

  group('a television leaves out what it cannot use', () {
    testWidgets('player settings on a desktop: all of it', (tester) async {
      await _playerSettings(tester);
      final seen = await _everything(tester);
      expect(
        seen,
        containsAll([
          'Casting',
          _english.allowRemoteControlTitle,
          _english.castReceiverTitle,
          'Minimize video to a floating window',
          _english.playerSettingsDebandingTitle,
          _english.settingsPlayerNativeLibassAccelTitle,
          _english.playerSettingsReplayGainTitle,
          _english.settingsPlayerVideoHWAccelTitle,
          _english.settingsPlayerBufferSizeTitle,
        ]),
      );
    }, variant: _windows);

    testWidgets('player settings on a television: no casting from it, no floating window', (tester) async {
      leanBackMode = true;
      await _playerSettings(tester, mpv: false);
      final seen = await _everything(tester);
      expect(seen, isNot(contains(_english.castReceiverTitle)));
      expect(seen, isNot(contains('Minimize video to a floating window')));
      // Played on from another app: the one casting row a television has.
      expect(seen, containsAll(['Casting', _english.allowRemoteControlTitle]));
    });

    testWidgets('"Let other apps control this device" is reached and switched by remote', (tester) async {
      leanBackMode = true;
      final container = await _playerSettings(tester, mpv: false);
      expect(container.read(videoPlayerSettingsProvider).allowRemoteControl, isTrue, reason: 'on by default');
      await _open(tester, _english.allowRemoteControlTitle);
      expect(container.read(videoPlayerSettingsProvider).allowRemoteControl, isFalse);
      final row = find.widgetWithText(SettingsListTile, _english.allowRemoteControlTitle);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: row);
      // The walk went on to the bottom; back up and press it again.
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
      await tester.pumpAndSettle();
      await _open(tester, _english.allowRemoteControlTitle);
      expect(container.read(videoPlayerSettingsProvider).allowRemoteControl, isTrue);
      await _saved(tester);
    });

    test('mpv\'s debanding and libass, only where mpv draws the picture', () {
      final settings = VideoPlayerSettingsModel(hardwareAccel: true);
      expect(mpvDrawsPicture(settings), isTrue);
      leanBackMode = true;
      expect(mpvDrawsPicture(settings), isFalse, reason: 'the frames go straight to the screen');
      expect(mpvDrawsPicture(settings.copyWith(hardwareAccel: false)), isTrue);
    });

    for (final television in [false, true]) {
      final where = television ? 'on a television' : 'on a desktop';
      final shown = television ? findsNothing : findsOneWidget;

      testWidgets('poster zoom $where', (tester) async {
        leanBackMode = television;
        await _rows(tester, (context, ref) => buildClientSettingsVisual(context, ref));
        final seen = await _everything(tester);
        expect(seen.contains(_english.settingsPosterPinch), !television);
      }, variant: _windows);

      testWidgets('the cast address $where', (tester) async {
        leanBackMode = television;
        await _rows(tester, buildClientSettingsAdvanced);
        expect(find.text('Cast server URL (advanced)'), shown);
      }, variant: _windows);

      testWidgets('a file picker\'s file button and the links button $where', (tester) async {
        leanBackMode = television;
        await pumpDpad(
          tester,
          overrides: await _overrides(),
          child: Column(
            children: [
              SizedBox(
                height: 80,
                child: FilePickerBar(urlPicked: (_) {}, onFilesPicked: (_) {}),
              ),
              const LinksMenuButton(
                links: [
                  ExternalLink(name: 'IMDb', url: 'https://www.imdb.com/title/tt0000001/', site: ExternalSite.imdb),
                ],
              ),
            ],
          ),
        );
        expect(find.text('file picker'), shown);
        expect(find.byTooltip(_english.links), shown);
      });

      test('the Downloads tab $where', () async {
        leanBackMode = television;
        final container = ProviderContainer(overrides: await _overrides());
        addTearDown(container.dispose);
        expect(container.read(showSyncButtonProviderProvider), !television);
      });
    }
  });
}
