// Settings that only mean something under another one sit indented beneath
// it and fold away when it is off; settings with no meaning on a television
// are not offered there. All by remote.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/models/settings/video_player_settings.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/home_settings_provider.dart';
import 'package:chudder/providers/settings/video_player_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/update_notifications_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_dashboard.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_download.dart';
import 'package:chudder/screens/settings/client_sections/client_settings_theme.dart';
import 'package:chudder/screens/settings/language_preferences_dialog.dart';
import 'package:chudder/screens/settings/player_settings_page.dart';
import 'package:chudder/screens/settings/profile_settings_page.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/util/custom_color_themes.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

/// The administrator with what the server keeps about them: their track
/// memory and leave to download.
class _ConfiguredUser extends AdminUser {
  @override
  AccountModel? build() => super.build()!.copyWith(
    policy: const UserPolicy(
      isAdministrator: true,
      enableContentDownloading: true,
      authenticationProviderId: '',
      passwordResetProviderId: '',
    ),
    userConfiguration: const UserConfiguration(rememberAudioSelections: true, rememberSubtitleSelections: false),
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

class _SeerrManager extends SeerrUser {
  @override
  SeerrUserModel? build() => SeerrUserModel(permissions: SeerrPermission.manageRequests.bit);
}

Future<List<Override>> _overrides() async {
  SharedPreferences.setMockInitialValues({});
  return [
    // The fakes' player, with a user of our own.
    ...playerFakes.skip(1),
    userProvider.overrideWith(_ConfiguredUser.new),
    syncProvider.overrideWith((ref) => _NoSync()),
    sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
  ];
}

late WidgetRef _ref;

/// [build]'s rows in a list, by remote.
Future<void> _rows(
  WidgetTester tester,
  List<Widget> Function(BuildContext, WidgetRef) build, {
  List<Override> more = const [],
}) async {
  await pumpDpad(
    tester,
    overrides: [...await _overrides(), ...more],
    child: Material(
      child: Consumer(
        builder: (context, ref, _) {
          _ref = ref;
          return ListView(children: build(context, ref));
        },
      ),
    ),
  );
}

/// The player settings, on mpv unless [mpv] is false: a television keeps its
/// native player, as switching would start mpv, which a test cannot.
Future<ProviderContainer> _playerSettings(WidgetTester tester, {bool mpv = true}) async {
  await pumpDpad(tester, overrides: await _overrides(), child: const PlayerSettingsPage());
  final container = ProviderScope.containerOf(tester.element(find.byType(PlayerSettingsPage)));
  if (mpv) {
    container.read(videoPlayerSettingsProvider.notifier).state = container
        .read(videoPlayerSettingsProvider)
        .copyWith(playerOptions: PlayerOptions.libMPV);
  }
  await tester.pumpAndSettle();
  return container;
}

/// Presses down until [text]'s row has the focus.
Future<void> _downTo(WidgetTester tester, String text) async {
  for (var i = 0; i < 200; i++) {
    // A row, not the page's scope (which holds every text) before anything
    // has the focus.
    final node = FocusManager.instance.primaryFocus;
    final focused = node is FocusScopeNode ? null : node?.context;
    if (focused != null &&
        find.descendant(of: find.byWidget(focused.widget), matching: find.text(text)).evaluate().isNotEmpty) {
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  fail('never reached "$text"');
}

/// Presses down until something in the row named [text] has the focus: a
/// shortcut's key button, beside its name.
Future<void> _downToRowOf(WidgetTester tester, String text) async {
  for (var i = 0; i < 200; i++) {
    final row = find.ancestor(of: find.text(text), matching: find.byType(Row)).evaluate().firstOrNull;
    final focused = FocusManager.instance.primaryFocus?.context;
    var inRow = false;
    if (row != null && focused is Element) {
      focused.visitAncestorElements((element) {
        inRow = element == row;
        return !inRow;
      });
    }
    if (inRow) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
  }
  fail('never reached the row of "$text"');
}

Future<void> _press(WidgetTester tester, String text) async {
  await _downTo(tester, text);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// How far in [text]'s row starts.
double _left(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dx;

/// A group's heading, as it is given (the label may draw it in capitals).
Finder _heading(String label) =>
    find.byWidgetPredicate((widget) => widget is SettingsLabelDivider && widget.label == label);

void main() {
  tearDown(() => leanBackMode = false);

  group('player settings on a desktop', () {
    final windows = TargetPlatformVariant.only(TargetPlatform.windows);

    testWidgets('ReplayGain\'s level sits indented under it and folds away with it', (tester) async {
      // On by default, with its level under it.
      final container = await _playerSettings(tester);
      await _downTo(tester, 'ReplayGain level');
      expect(_left(tester, 'ReplayGain level'), greaterThan(_left(tester, 'ReplayGain')));

      // Off, the level folds away and the remote does not land on it.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(videoPlayerSettingsProvider).enableReplayGain, isFalse);
      expect(find.text('ReplayGain level'), findsNothing);

      // On again, it comes back and is reached.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      await _downTo(tester, 'ReplayGain level');
    }, variant: windows);

    testWidgets('the speed boost\'s rate shows under the switch', (tester) async {
      final container = await _playerSettings(tester);
      expect(find.text('Speed boost rate'), findsNothing);
      await _press(tester, 'Enable speed boost');
      expect(container.read(videoPlayerSettingsProvider).enableSpeedBoost, isTrue);
      expect(find.text('Speed boost rate'), findsOneWidget);
      expect(_left(tester, 'Speed boost rate'), greaterThan(_left(tester, 'Enable speed boost')));
      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      // The track memory is the language dialog's now.
      expect(find.text('Set audio track based on previous item'), findsNothing);
      final walk = await walkDpad(tester);
      walk.expectAllReachable(within: find.byType(PlayerSettingsPage));
    }, variant: windows);

    testWidgets('"Ask if I\'m still watching" is off by default, and its count of episodes shows under it', (tester) async {
      final container = await _playerSettings(tester);
      expect(container.read(videoPlayerSettingsProvider).stillWatchingPrompt, isFalse);
      expect(find.text('Episodes in a row before asking'), findsNothing);
      await _press(tester, "Ask if I'm still watching");
      expect(container.read(videoPlayerSettingsProvider).stillWatchingPrompt, isTrue);
      await _downTo(tester, 'Episodes in a row before asking');
      expect(
        _left(tester, 'Episodes in a row before asking'),
        greaterThan(_left(tester, "Ask if I'm still watching")),
      );
    }, variant: windows);
  });

  testWidgets('the shortcuts open by remote, the sharper scaling one on Windows only', (tester) async {
    await _playerSettings(tester);
    await _press(tester, 'Keyboard shortcuts');
    // Its rows by remote: the key buttons beside the names.
    await _downToRowOf(tester, 'Subtitles later');
    if (defaultTargetPlatform == TargetPlatform.windows) {
      await _downToRowOf(tester, 'Next upscaling quality');
    } else {
      expect(find.text('Next upscaling quality'), findsNothing);
    }
    final walk = await walkDpad(tester, maxStops: 400);
    walk.expectAllReachable(within: find.byType(PlayerSettingsPage));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.macOS}));

  testWidgets('on a television: no speed boost, no keyboard shortcuts, no orientation', (tester) async {
    leanBackMode = true;
    await _playerSettings(tester, mpv: false);
    final walk = await walkDpad(tester, maxStops: 400);
    walk.expectAllReachable(within: find.byType(PlayerSettingsPage));
    // The whole page has been walked, so every row has been built.
    expect(find.text('Enable speed boost'), findsNothing);
    expect(_heading('Gestures'), findsNothing, reason: 'an empty group goes');
    expect(find.text('Keyboard shortcuts'), findsNothing);
    expect(find.text('Player orientation'), findsNothing);
  });

  testWidgets('on a phone the orientation is offered, and reached', (tester) async {
    await _playerSettings(tester);
    await _downTo(tester, 'Player orientation');
  });

  testWidgets('pure black only with a dark theme, single colour only for a colour of two', (tester) async {
    await _rows(tester, buildClientSettingsTheme);
    final notifier = _ref.read(clientSettingsProvider.notifier);

    notifier.setThemeMode(ThemeMode.light);
    notifier.setThemeColor(ColorThemes.chudderBlue);
    await tester.pumpAndSettle();
    expect(find.text('Amoled black'), findsNothing);
    expect(find.text('Single colour'), findsNothing);

    notifier.setThemeMode(ThemeMode.dark);
    notifier.setThemeColor(ColorThemes.fladder);
    await tester.pumpAndSettle();
    expect(find.text('Amoled black'), findsOneWidget);
    expect(find.text('Single colour'), findsOneWidget);
    expect(_left(tester, 'Amoled black'), greaterThan(_left(tester, 'Mode')));
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));

    await _press(tester, 'Amoled black');
    expect(_ref.read(clientSettingsProvider).amoledBlack, isTrue);
    // The settings are saved a second after the last change.
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('what the banner shows goes with the banner', (tester) async {
    await _rows(tester, buildClientSettingsDashboard);
    expect(find.text('Banner information'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(ListView));

    _ref.read(homeSettingsProvider.notifier).update((value) => value.copyWith(homeBanner: HomeBanner.hide));
    await tester.pumpAndSettle();
    expect(find.text('Banner information'), findsNothing);
  });

  testWidgets('downloads on a phone, not on a television', (tester) async {
    await _rows(tester, (context, ref) => buildClientSettingsDownload(context, ref, (_) {}));
    expect(_heading('Downloads'), findsOneWidget);

    leanBackMode = true;
    await tester.pumpWidget(const SizedBox());
    await _rows(tester, (context, ref) => buildClientSettingsDownload(context, ref, (_) {}));
    expect(_heading('Downloads'), findsNothing);
  });

  testWidgets('Wi-Fi only is offered on a phone, not on a computer', (tester) async {
    await _rows(tester, (context, ref) => buildClientSettingsDownload(context, ref, (_) {}));
    expect(
      find.text('Require Wi-Fi'),
      debugDefaultTargetPlatformOverride == TargetPlatform.android ? findsOneWidget : findsNothing,
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.android, TargetPlatform.windows}));

  testWidgets('notifications for Seerr requests only where there are notifications', (tester) async {
    for (final supported in [true, false]) {
      await tester.pumpWidget(const SizedBox());
      await _rows(
        tester,
        (context, ref) => buildProfileSettingsItems(context, ref),
        more: [
          supportsNotificationsProvider.overrideWithValue(supported),
          seerrUserProvider.overrideWith(_SeerrManager.new),
        ],
      );
      expect(
        find.text('Notifications for Seerr requests', skipOffstage: false),
        supported ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('the account\'s track memory is in the language preferences, by remote', (tester) async {
    await openDpad(tester, (context) => showLanguagePreferences(context), overrides: await _overrides());
    expect(find.text('On your account'), findsOneWidget);
    expect(find.text('Set audio track based on previous item'), findsOneWidget);
    expect(find.text('Set subtitle track based on previous item'), findsOneWidget);
    final walk = await walkDpad(tester);
    walk.expectAllReachable(within: find.byType(Dialog));
  });

  testWidgets('asking at launch and the time-out are offered only with a lock', (tester) async {
    await _rows(tester, (context, ref) => buildProfileSettingsItems(context, ref));
    expect(find.text('Show auth-method on app lock'), findsNothing);
    expect(find.text('Time-out'), findsNothing);

    final user = _ref.read(userProvider)!;
    _ref.read(userProvider.notifier).userState = user.copyWith(authMethod: Authentication.passcode);
    await tester.pumpAndSettle();
    expect(find.text('Show auth-method on app lock'), findsOneWidget);
    expect(_left(tester, 'Show auth-method on app lock'), greaterThan(_left(tester, 'App lock')));
    await _downTo(tester, 'Show auth-method on app lock');
    expect(_left(tester, 'Time-out'), greaterThan(_left(tester, 'App lock')));
    await _downTo(tester, 'Time-out');
  });

  testWidgets('the profile page has one subtitles group, Bazarr in it', (tester) async {
    await _rows(tester, (context, ref) => buildProfileSettingsItems(context, ref));
    expect(_heading('Subtitles'), findsOneWidget);
    await _downTo(tester, 'Bazarr');
    // Straight after the subtitle mode, in the same group.
    expect(tester.getTopLeft(find.text('Bazarr')).dy, greaterThan(tester.getTopLeft(find.text('Subtitle mode')).dy));
  });
}
