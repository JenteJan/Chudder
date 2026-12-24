// The whole app around one of its screens, for the screen renders: the real
// router, side bar, mini player overlay and theme, signed in to the pretend
// server in fake_server.dart, in a given button look, at a given window size
// and with that size's input (touch on phones and tablets, a mouse on the
// desktop, a remote on the television).
//
// Every render asserts the screen built without exceptions or overflow, so
// these double as layout regression tests for every look. With
// LOOK_CAPTURE_DIR set each also writes `<look>__<screen>_<size>__<test>.png`.
//
// Run (all screens, looks and sizes; ~2 minutes):
//   LOOK_CAPTURE_DIR=<caps> flutter test test/screens_render
//   python test/screens_render/build_review_sheets.py <caps> <sheets>
// Narrow it with --dart-define=CHUDDER_TEST_LOOK=glass and/or
// --dart-define=SCREENS_RENDER_SIZES=phone,tv.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart' show DeepLink, PageRouteInfo;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/seerr_credentials_model.dart';
import 'package:chudder/models/settings/arguments_model.dart';
import 'package:chudder/models/settings/client_settings_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/models/syncing/sync_settings_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/image_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/router_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket.dart';
import 'package:chudder/providers/websocket/jellyfin_websocket_provider.dart';
import 'package:chudder/routes/auto_router.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout_model.dart';
import 'package:chudder/util/poster_defaults.dart';
import 'package:chudder/util/themes_data.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/media_query_scaler.dart';
import 'package:chudder/widgets/navigation_scaffold/components/minimized_player_overlay.dart';
import 'package:chudder/widgets/navigation_scaffold/components/window_chrome_overlay.dart';
import 'package:chudder/widgets/navigation_scaffold/persistent_navigation_chrome.dart';
import 'package:chudder/widgets/screensaver/screensaver.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';

import '../../helpers/look_capture.dart';
import 'art.dart';
import 'fake_server.dart';

/// The window sizes every screen is rendered at.
enum ScreenSize {
  phone(Size(412, 915), TargetPlatform.android, InputDevice.touch),
  tablet(Size(800, 1280), TargetPlatform.android, InputDevice.touch),
  desktop(Size(1600, 900), TargetPlatform.windows, InputDevice.pointer),
  tv(Size(1920, 1080), TargetPlatform.android, InputDevice.dPad),

  /// An ultrawide desktop window, where anything that spans the page shows
  /// as a bar. Only when asked for, by a test's sizes or SCREENS_RENDER_SIZES.
  wide(Size(2560, 1080), TargetPlatform.windows, InputDevice.pointer),

  /// A desktop window dragged tall and narrow: wider than a phone, so the
  /// tablet layout, but portrait-shaped. Only when asked for, as [wide].
  narrow(Size(720, 1200), TargetPlatform.windows, InputDevice.pointer),

  /// The desktop window steered with the arrow keys: a pad as the input, but
  /// a desk and no television (AdaptiveLayout.televisionOf). Only when asked
  /// for, as [wide].
  deskKeys(Size(1600, 900), TargetPlatform.windows, InputDevice.dPad),

  /// A television as the app sees one: 960 x 540, a 1080p screen at twice
  /// the density, drawn through the app's scaler as in main.dart - so a
  /// control's size on screen is not the size it lays out at. Only when asked
  /// for, as [wide].
  tvSmall(Size(960, 540), TargetPlatform.android, InputDevice.dPad),

  /// A laptop's window steered with a pad - a keyboard's arrows or a
  /// controller - at 1280 x 800: a desk, no television. Only when asked for,
  /// as [wide].
  deskPad(Size(1280, 800), TargetPlatform.windows, InputDevice.dPad),

  /// The same at 1920 x 1080. Only when asked for, as [wide].
  deskPadLarge(Size(1920, 1080), TargetPlatform.windows, InputDevice.dPad);

  const ScreenSize(this.size, this.platform, this.input);

  final Size size;
  final TargetPlatform platform;
  final InputDevice input;

  bool get isDesktop => platform == TargetPlatform.windows;
  bool get isTv => this == ScreenSize.tv || this == ScreenSize.tvSmall;

  ViewSize get viewSize => switch (this) {
    ScreenSize.phone => ViewSize.phone,
    ScreenSize.tablet => ViewSize.tablet,
    ScreenSize.desktop => ViewSize.tablet,
    ScreenSize.tv || ScreenSize.tvSmall => ViewSize.television,
    ScreenSize.wide => ViewSize.desktop,
    ScreenSize.narrow => ViewSize.tablet,
    ScreenSize.deskKeys || ScreenSize.deskPad => ViewSize.tablet,
    ScreenSize.deskPadLarge => ViewSize.desktop,
  };

  /// Sizes a render only gets when its test names them.
  bool get onlyWhenAsked =>
      this == ScreenSize.wide ||
      this == ScreenSize.narrow ||
      this == ScreenSize.deskKeys ||
      this == ScreenSize.tvSmall ||
      this == ScreenSize.deskPad ||
      this == ScreenSize.deskPadLarge;

  LayoutMode get layoutMode => size.width < 960 && !isTv ? LayoutMode.single : LayoutMode.dual;
}

/// The looks to render in: every look, or only the one a run forces with
/// --dart-define=CHUDDER_TEST_LOOK=glass.
List<ButtonLook> get renderLooks {
  final forced = ButtonLook.values.asNameMap()[const String.fromEnvironment('CHUDDER_TEST_LOOK')];
  return forced == null ? ButtonLook.values : [forced];
}

/// The sizes to render at: all, or a comma list in SCREENS_RENDER_SIZES.
List<ScreenSize> get renderSizes {
  const only = String.fromEnvironment('SCREENS_RENDER_SIZES');
  if (only.isEmpty) return ScreenSize.values.where((size) => !size.onlyWhenAsked).toList();
  final names = only.split(',');
  return ScreenSize.values.where((s) => names.contains(s.name)).toList();
}

/// [seerr] signs the account in to a Seerr server too, which is what puts
/// Discover in the side bar: without it the Seerr page had no entry to light.
AccountModel screenAccount({bool seerr = false}) => AccountModel(
  name: 'Jamie',
  id: 'user',
  avatar: '',
  lastUsed: DateTime(2026, 11, 28),
  credentials: CredentialsModel(url: 'https://media.example.com', serverName: 'Home Media', token: 't'),
  userSettings: UserSettings(),
  seerrCredentials: seerr ? const SeerrCredentialsModel(serverUrl: 'https://seerr.example.com', apiKey: 'k') : null,
  policy: const UserPolicy(
    isAdministrator: true,
    enableSubtitleManagement: true,
    enableCollectionManagement: true,
    enableContentDownloading: true,
    authenticationProviderId: '',
    passwordResetProviderId: '',
  ),
);

class _User extends User {
  _User(this.account);
  final AccountModel? account;
  @override
  AccountModel? build() => account;
}

/// No live socket to the pretend server: a real one fails on its own clock
/// and leaves a reconnect timer behind a long render.
class _NoSocket extends JellyfinWebSocketController {
  @override
  WebSocketConnectionState build() => WebSocketConnectionState.disconnected;
}

/// A socket that is up and never says anything.
class _QuietSocket extends JellyfinWebSocketController {
  @override
  WebSocketConnectionState build() => WebSocketConnectionState.connected;

  @override
  WebSocketConnectionState get currentState => WebSocketConnectionState.connected;
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _Api extends JellyApi {
  _Api(this.cat);
  final Catalogue cat;
  @override
  JellyService build() => JellyService(ref, ScreenFakeApi(cat));
}

/// A player that is never started, whose "video" is a still of what is
/// playing, so the player screens have a picture under their controls.
class _IdlePlayer extends VideoPlayerNotifier {
  _IdlePlayer(super.ref) {
    state = _StillFrame(ref: ref);
  }
}

class _StillFrame extends MediaControlsWrapper {
  _StillFrame({required super.ref});

  @override
  Widget? videoWidget(Key key, BoxFit fit, {FilterQuality filterQuality = FilterQuality.low}) {
    final item = ref.read(playBackModel)?.item;
    if (item == null) return null;
    return Image.file(File(artFile('${item.id}-still', ArtShape.backdrop)), key: key, fit: fit);
  }
}

/// Downloads that never touch a database.
class NoSync extends StateNotifier<SyncSettingsModel> implements SyncNotifier {
  NoSync([SyncSettingsModel? state]) : super(state ?? SyncSettingsModel());

  @override
  Future<SyncedItem?> getSyncedItem(String? id) async => null;

  @override
  Future<int> get directorySize async => 3 * 1024 * 1024 * 1024;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) return null;
    // Nothing is downloaded, so a mark has nothing to change here.
    if (const [#updateFavoriteItem, #updatePlayedItem].contains(invocation.memberName)) return Future<void>.value();
    return Completer<Never>().future;
  }
}

/// Faults in the app the renders have found, reported on every run (printed
/// once per render) instead of failing it, so the renders keep guarding the
/// layout while these wait for a fix in lib/. Remove an entry once fixed.
class KnownIssue {
  const KnownIssue(this.pattern, this.note);
  final String pattern;
  final String note;
}

const knownIssues = <KnownIssue>[];

/// Issues printed so far this run, so each prints once.
final Set<String> reported = {};

/// One render: the app at [size] in [look], opened at [path].
class ScreenRender {
  ScreenRender(this.tester, {required this.look, required this.size});

  final WidgetTester tester;
  final ButtonLook look;
  final ScreenSize size;
  final Catalogue cat = Catalogue();
  late AutoRouter router;
  late ProviderContainer container;
  final List<String> problems = [];
  bool _closing = false;
  FlutterExceptionHandler? _previousOnError;

  /// Pumps the app opened at [path] and lets it load. [signedIn] false opens
  /// with nobody signed in (the login screen); [seerr] signs in to Seerr too.
  /// [devicePixelRatio] and [statusBar] stand in for a real phone's screen
  /// density and status bar height (24 by default) where those matter.
  Future<void> open(
    String path, {
    double devicePixelRatio = 1,
    double? statusBar,
    bool signedIn = true,
    bool seerr = false,
    List<Override> overrides = const [],

    /// The player, in place of one that plays nothing.
    VideoPlayerNotifier Function(Ref ref)? player,
    ClientSettingsModel Function(ClientSettingsModel)? settings,
    Map<String, Object> prefs = const {},
    List<SyncedItem> synced = const [],
    bool layoutFollowsWindow = false,

    /// Whether the app's socket to the server is connected.
    bool socketUp = false,

    /// Called with the app's container before its first frame, for a render
    /// that times what the app does from its very start.
    void Function(ProviderContainer container)? onContainer,
  }) async {
    debugDefaultTargetPlatformOverride = size.platform;
    MediaControlsWrapper.useSystemMediaSession = false;
    FocusManager.instance.highlightStrategy = size.isTv
        ? FocusHighlightStrategy.alwaysTraditional
        : FocusHighlightStrategy.automatic;
    tester.view.physicalSize = size.size * devicePixelRatio;
    tester.view.devicePixelRatio = devicePixelRatio;
    addTearDown(tester.view.reset);

    final onError = _previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      // Network images in the test binding answer 400; nothing here asks for
      // one on purpose, but a stray avatar URL must not fail the render.
      if (text.contains('HTTP request failed') || text.contains('NetworkImageLoadException')) return;
      final where =
          details.stack
              ?.toString()
              .split('\n')
              .where((line) => line.contains('package:chudder/'))
              .take(3)
              .map((line) => line.replaceFirst(RegExp(r'^#\d+\s+'), ''))
              .join(' <- ') ??
          '';
      final summary = '${text.split('\n').first} @ $where';
      final known = knownIssues.where((issue) => text.contains(issue.pattern)).firstOrNull;
      if (_closing || known != null) {
        // Reported, not failed: see [knownIssues].
        if (reported.add(summary)) {
          // ignore: avoid_print
          print(
            'screens_render ${_closing ? 'teardown' : 'known'} issue: $summary${known == null ? '' : ' (${known.note})'}',
          );
        }
        return;
      }
      // ignore: avoid_print
      print('screens_render problem: $summary');
      problems.add(summary);
      onError?.call(details);
    };

    // Desktop window calls (title, full screen) have no plugin under test.
    for (final channel in const ['window_manager', 'screen_retriever']) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(channel), (call) async {
        if (call.method.startsWith('is')) return false;
        return null;
      });
    }

    SharedPreferences.setMockInitialValues(prefs);
    final preferences = await SharedPreferences.getInstance();
    await loadLookCaptureFonts(tester);

    // CHUDDER_TEST_LIGHT=true draws the whole app in the light theme.
    const light = bool.fromEnvironment('CHUDDER_TEST_LIGHT');
    final darkTheme = FladderTheme.theme(
      FladderTheme.defaultScheme(Brightness.dark),
      DynamicSchemeVariant.tonalSpot,
      look: look,
    );
    final lightTheme = FladderTheme.theme(
      FladderTheme.defaultScheme(Brightness.light),
      DynamicSchemeVariant.tonalSpot,
      look: look,
    );
    // The app's theme; the dark one stays the dark one for what is always
    // dark (the player), as ThemesData has it in the app.
    final theme = light ? lightTheme : darkTheme;
    var clientSettings = ClientSettingsModel.defaultModel().copyWith(
      buttonLook: look,
      themeMode: light ? ThemeMode.light : ThemeMode.dark,
      checkForUpdates: false,
    );
    if (settings != null) clientSettings = settings(clientSettings);

    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        argumentsStateProvider.overrideWith(
          (ref) => ArgumentsModel(htpcMode: size.isTv, leanBackMode: size.isTv, skipNotifications: true),
        ),
        userProvider.overrideWith(() => _User(signedIn ? screenAccount(seerr: seerr) : null)),
        connectivityStatusProvider.overrideWith(_Online.new),
        jellyfinWebSocketControllerProvider.overrideWith(socketUp ? _QuietSocket.new : _NoSocket.new),
        jellyApiProvider.overrideWith(() => _Api(cat)),
        imageUtilityProvider.overrideWith((ref) => FileArtImages(ref: ref)),
        videoPlayerProvider.overrideWith(player ?? _IdlePlayer.new),
        incognitoModeProvider.overrideWith((ref) => false),
        syncProvider.overrideWith((ref) => NoSync(SyncSettingsModel(items: synced))),
        clientSettingsProvider.overrideWith((ref) {
          final notifier = ClientSettingsNotifier(ref);
          notifier.state = clientSettings;
          return notifier;
        }),
        ...overrides,
      ],
    );
    onContainer?.call(container);

    final layout = AdaptiveLayoutModel(
      viewSize: size.viewSize,
      layoutMode: size.layoutMode,
      inputDevice: size.input,
      television: size.isTv,
      platform: size.platform,
      isDesktop: size.isDesktop,
      posterDefaults: const PosterDefaults(size: 350, ratio: 0.55),
      controller: const {},
      sideBarWidth: 0,
      topBarHeight: 0,
      statusBarHeight: size.isDesktop || size.isTv ? 0 : statusBar ?? 24,
    );
    final padding = size.isDesktop
        ? const EdgeInsets.only(top: defaultTitleBarHeight, bottom: 16)
        : size.isTv
        ? const EdgeInsets.only(top: 4, bottom: 16)
        : EdgeInsets.only(top: statusBar ?? 24, bottom: 16);

    // One instance for the life of the render, as the app's own const Main
    // below its AdaptiveLayoutBuilder: a window resize then reaches only what
    // reads the size, not the whole app through a new _App every step.
    final page = _App(theme: theme, darkTheme: darkTheme, lightTheme: lightTheme, path: path, scaled: size == ScreenSize.tvSmall, onRouter: (r) => router = r);
    // With [layoutFollowsWindow] the view size and layout mode follow the
    // window as it is resized, at the app's own breakpoints (600 and 960):
    // a window dragged narrow switches layouts the way the app's does.
    final Widget app = layoutFollowsWindow
        ? Builder(
            builder: (context) {
              final width = MediaQuery.sizeOf(context).width;
              return AdaptiveLayout(
                data: layout.copyWith(
                  viewSize: width < 600 ? ViewSize.phone : (width < 1920 ? ViewSize.tablet : ViewSize.desktop),
                  layoutMode: width < 960 ? LayoutMode.single : LayoutMode.dual,
                ),
                child: page,
              );
            },
          )
        : AdaptiveLayout(data: layout, child: page);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Builder(
          builder: (context) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(
                padding: padding,
                viewPadding: padding,
                navigationMode: size.isTv ? NavigationMode.directional : NavigationMode.traditional,
              ),
              child: app,
            );
          },
        ),
      ),
    );
    await settle();
  }

  /// Lets requests land, routes finish and pictures decode.
  Future<void> settle({int rounds = 12}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Pushes [route] over whatever is showing.
  Future<void> push(PageRouteInfo route) async {
    unawaited(router.push(route));
    await settle();
  }

  /// Scrolls the page's main list (the tallest vertical one) by [pixels].
  Future<void> scroll(double pixels) async {
    ScrollableState? best;
    var bestHeight = 0.0;
    for (final element in find.byType(Scrollable).evaluate()) {
      final state = (element as StatefulElement).state as ScrollableState;
      if (state.position.axis != Axis.vertical) continue;
      final box = element.renderObject as RenderBox?;
      if (box == null || !box.hasSize) continue;
      if (box.size.height > bestHeight) {
        best = state;
        bestHeight = box.size.height;
      }
    }
    if (best == null) return;
    final position = best.position;
    position.jumpTo((position.pixels + pixels).clamp(position.minScrollExtent, position.maxScrollExtent));
    await settle(rounds: 4);
  }

  /// Scrolls the page's main list down until [finder] is built and in view.
  Future<bool> scrollTo(Finder finder, {int tries = 30}) async {
    // Every vertical list on the page in turn: a two-pane page has two.
    final lists = [
      for (final element in find.byType(Scrollable).evaluate())
        if (((element as StatefulElement).state as ScrollableState).position.axis == Axis.vertical)
          element.state as ScrollableState,
    ];
    for (final list in lists) {
      for (var i = 0; i < tries && finder.evaluate().isEmpty; i++) {
        final position = list.position;
        if (position.pixels >= position.maxScrollExtent) break;
        position.jumpTo((position.pixels + size.size.height * 0.5).clamp(0, position.maxScrollExtent));
        await settle(rounds: 2);
      }
      if (finder.evaluate().isNotEmpty) break;
    }
    if (finder.evaluate().isEmpty) return false;
    await Scrollable.ensureVisible(tester.element(finder.first), alignment: 0.1);
    await settle(rounds: 4);
    return true;
  }

  /// Opens [path] in the running app.
  Future<void> go(String path) async {
    await router.navigatePath(path);
    await settle();
  }

  /// Asserts the screen is sound, and saves a capture when captures are on.
  Future<void> capture(String screen) async {
    await settle(rounds: 4);
    // Overflow and build errors surface as FlutterErrors (collected above)
    // or as the pending exception.
    final pending = tester.takeException();
    if (pending != null) problems.add('$pending'.split('\n').first);
    await lookCaptureAfter(tester, '${screen}_${size.name}');
  }

  /// Takes the app down so nothing it started keeps a timer running.
  Future<void> close() async {
    _closing = true;
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    debugDefaultTargetPlatformOverride = null;
    if (_previousOnError != null) FlutterError.onError = _previousOnError;
  }
}

class _App extends ConsumerStatefulWidget {
  const _App({required this.theme, required this.darkTheme, required this.lightTheme, required this.path, required this.scaled, required this.onRouter});

  final ThemeData theme;
  final ThemeData darkTheme;
  final ThemeData lightTheme;
  final String path;

  /// Drawn through the television's scaler; see [ScreenSize.tvSmall].
  final bool scaled;
  final void Function(AutoRouter router) onRouter;

  @override
  ConsumerState<_App> createState() => _AppState();
}

class _AppState extends ConsumerState<_App> {
  late final AutoRouter autoRouter = AutoRouter(ref: ref);

  @override
  void initState() {
    super.initState();
    widget.onRouter(autoRouter);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(routerProvider.notifier).state = autoRouter;
    });
  }

  /// The themes for a look changed while the app runs, as the app's own
  /// AdaptiveColor rebuilds them: built once, a live switch left the old look
  /// on screen in the renders while the app itself followed.
  (ButtonLook, ThemeData, ThemeData, ThemeData)? _relooked;

  @override
  Widget build(BuildContext context) {
    final look = ref.watch(clientSettingsProvider.select((value) => value.buttonLook));
    var (theme, darkTheme, lightTheme) = (widget.theme, widget.darkTheme, widget.lightTheme);
    if (look != widget.theme.extension<ButtonLookData>()?.look) {
      if (_relooked?.$1 != look) {
        ThemeData make(Brightness b) =>
            FladderTheme.theme(FladderTheme.defaultScheme(b), DynamicSchemeVariant.tonalSpot, look: look);
        final dark = make(Brightness.dark);
        final light = make(Brightness.light);
        _relooked = (look, widget.theme.brightness == Brightness.light ? light : dark, dark, light);
      }
      (_, theme, darkTheme, lightTheme) = _relooked!;
    }
    return ThemesData(
      light: lightTheme,
      dark: darkTheme,
      child: MaterialApp.router(
        theme: theme,
        darkTheme: theme,
        themeMode: ThemeMode.dark,
        debugShowCheckedModeBanner: false,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        // As the app's own builder: the screensaver over everything.
        builder: (context, child) => ScreensaverHost(
          child: MediaQueryScaler(
            enable: widget.scaled,
            child: KeyboardHost(
              child: Stack(
                children: [
                  PersistentNavigationChrome(router: autoRouter, child: child ?? const SizedBox()),
                  Overlay(
                    initialEntries: [OverlayEntry(builder: (_) => MinimizedPlayerOverlay(router: autoRouter))],
                  ),
                  WindowChromeOverlay(router: autoRouter),
                ],
              ),
            ),
          ),
        ),
        routerConfig: autoRouter.config(
          deepLinkBuilder: (_) => DeepLink.path(widget.path),
          navigatorObservers: () => [ref.read(modalDimProvider).observer()],
        ),
      ),
    );
  }
}

/// Registers one render per look and size: `<screen> <look> <size>`.
void renderScreen(
  String screen,
  Future<void> Function(ScreenRender r) body, {
  List<ScreenSize>? sizes,
  bool skip = false,
}) {
  for (final look in renderLooks) {
    for (final size in sizes ?? renderSizes) {
      // The wide and narrow windows run when their test names them, unless the sizes were
      // narrowed on the command line.
      final asked = sizes != null && size.onlyWhenAsked && const String.fromEnvironment('SCREENS_RENDER_SIZES').isEmpty;
      if (!asked && !renderSizes.contains(size)) continue;
      testWidgets('$screen ${look.name} ${size.name}', skip: skip, timeout: const Timeout(Duration(minutes: 2)), (
        tester,
      ) async {
        final r = ScreenRender(tester, look: look, size: size);
        try {
          await body(r);
        } finally {
          await r.close();
        }
        // After close, which hands FlutterError.onError back.
        expect(r.problems, isEmpty, reason: 'built with errors at ${size.name} in ${look.name}');
      });
    }
  }
}

/// Moves the remote's selection [steps] presses in [key]'s direction.
Future<void> press(ScreenRender r, LogicalKeyboardKey key, [int steps = 1]) async {
  for (var i = 0; i < steps; i++) {
    await r.tester.sendKeyEvent(key);
    await r.tester.pump(const Duration(milliseconds: 150));
  }
  await r.settle(rounds: 3);
}
