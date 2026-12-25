import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:auto_route/auto_route.dart' show DeepLink;

import 'package:chudder/util/gpu_memory.dart';
import 'package:chudder/util/held_settings_store.dart';
import 'package:chudder/util/instance_slot.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/frozen_frost.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/providers/navigation_history_provider.dart';
import 'package:chudder/widgets/shared/back_intent_dpad.dart';
import 'package:chudder/bootstrap/app_bootstrap.dart';
import 'package:chudder/bootstrap/platform/platform_app_wrapper.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/localization_delegates.dart';
import 'package:chudder/perf_bench/perf_bench.dart';
import 'package:chudder/profiles/decoder_capabilities.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/crash_log_provider.dart';
import 'package:chudder/providers/low_memory_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/routes/auto_router.dart';
import 'package:chudder/services/external_open.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/android_back.dart';
import 'package:chudder/util/application_info.dart';
import 'package:chudder/util/deep_link_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/themes_data.dart';
import 'package:chudder/util/web_navigation_guard/web_navigation_guard.dart';
import 'package:chudder/util/window_drag_strip.dart';
import 'package:chudder/widgets/media_query_scaler.dart';
import 'package:chudder/widgets/navigation_scaffold/components/minimized_player_overlay.dart';
import 'package:chudder/widgets/navigation_scaffold/persistent_navigation_chrome.dart';
import 'package:chudder/widgets/navigation_scaffold/components/window_chrome_overlay.dart';
import 'package:chudder/widgets/pip_lifecycle_controller.dart';
import 'package:chudder/widgets/screensaver/screensaver.dart';
import 'package:chudder/widgets/shared/adaptive_color.dart';
import 'package:chudder/widgets/shared/modal_dim.dart';
import 'package:chudder/wrappers/players/mpv_contexts.dart';
import 'package:chudder/wrappers/players/mpv_filter_probe.dart';

void main(List<String> args) async {
  // Does nothing without --perf-bench; must precede the binding.
  PerfBench.startIfRequested(args);
  WidgetsFlutterBinding.ensureInitialized();
  installWebNavigationGuard();
  // The video decoders, for the profile the first film is asked with: from
  // the platform's cache after the first run, so ready well before then.
  unawaited(DecoderCapabilities.load());

  // Before anything talks to the server: a second window goes by its own id.
  await claimInstanceSlot();
  // Before any player is made: mpv contexts an earlier isolate of this
  // process left behind would call into it and abort the process.
  await MpvContexts.releaseLeftovers();
  // Which sound filters this libmpv has, for night mode and dialogue boost:
  // a few milliseconds on a background isolate, done before any film starts.
  unawaited(probeMpvAudioFilters());
  // A file opened with Chudder: on the command line (Windows, Linux), or
  // from the host (a Mac's open, a phone's file manager, a copy already
  // running). Played once the app is on its home screen.
  ExternalOpenQueue.instance.add(externalFilesFromArguments(args));
  unawaited(ExternalOpenChannel.attach(ExternalOpenQueue.instance));
  HeldSettingsStore.install();
  final bootstrap = await bootstrapApplication(args);
  // The card's memory against Windows' budget: whether a game is in front,
  // and a line in the log when it changes.
  GpuMemoryWatch.start();

  // A television has no touch screen: the selection is always marked.
  // Flutter decides by the last input, and since 3.47 takes no key from
  // Android's virtual keyboard as a reason to mark it - the device a phone's
  // TV-remote app and adb both send their keys from. Every button's mark went
  // missing with them.
  // A computer started as a media centre (--htpc) is steered the same way,
  // from the sofa with a remote, keyboard or game pad.
  if (bootstrap.argumentsModel.leanBackMode || bootstrap.argumentsModel.htpcMode) {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }

  runApp(
    ProviderScope(
      // Riverpod 3 retries a failing provider by itself; the app already
      // decides when to ask a server again, so keep failures as they were.
      retry: (retryCount, error) => null,
      overrides: [
        sharedPreferencesProvider.overrideWith((ref) => bootstrap.sharedPreferences),
        applicationInfoProvider.overrideWith((ref) => bootstrap.applicationInfo),
        crashLogProvider.overrideWith((ref) => bootstrap.crashProvider),
        argumentsStateProvider.overrideWith((ref) => bootstrap.argumentsModel),
        syncProvider.overrideWith((ref) => SyncNotifier(ref, bootstrap.applicationDirectory)),
      ],
      child: PerfBench.wrap(
        AdaptiveLayoutBuilder(
          child: (context) => const Main(),
        ),
      ),
    ),
  );
}

class Main extends ConsumerWidget {
  const Main({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PlatformAppWrapper(
      builder: (context, autoRouter) {
        return _FladderApp(
          autoRouter: autoRouter,
        );
      },
    );
  }
}

class _FladderApp extends ConsumerWidget {
  const _FladderApp({
    required this.autoRouter,
  });

  final AutoRouter autoRouter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Kept running for the life of the app: it watches the machine's memory
    // and lets go of artwork when the player opens.
    ref.listen(lowMemoryProvider, (_, _) {});
    // Spinners and shimmer keep turning behind a game only while something
    // plays (see showAnimations).
    ref.listen(mediaPlaybackProvider.select((value) => value.playing), (_, playing) => mediaPlaying.value = playing);
    final themeMode = ref.watch(clientSettingsProvider.select((value) => value.themeMode));
    final amoledBlack = ref.watch(clientSettingsProvider.select((value) => value.amoledBlack));
    final mouseDrag = ref.watch(clientSettingsProvider.select((value) => value.mouseDragSupport));
    final language = ref.watch(clientSettingsProvider
        .select((value) => value.selectedLocale ?? WidgetsBinding.instance.platformDispatcher.locale));
    final scrollBehaviour = const MaterialScrollBehavior();
    final amoledOverwrite = amoledBlack ? Colors.black : null;

    return AdaptiveColor(
      child: (darkTheme, lightTheme) => ThemesData(
        light: lightTheme,
        dark: darkTheme,
        child: MaterialApp.router(
          onNavigationNotification: keepBackInApp,
          theme: lightTheme,
          // Dragging the page with a mouse, as with a finger, when asked for.
          scrollBehavior: scrollBehaviour.copyWith(
            dragDevices: {
              ...scrollBehaviour.dragDevices,
              mouseDrag ? PointerDeviceKind.mouse : null,
            }.nonNulls.toSet(),
          ),
          localizationsDelegates: FladderLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: language,
          localeResolutionCallback: (locale, supportedLocales) {
            const fallback = Locale('en');
            if (locale == null) return fallback;
            if (supportedLocales.contains(locale)) {
              return locale;
            }
            final matchByLanguage = supportedLocales.firstWhere(
              (l) => l.languageCode == locale.languageCode,
              orElse: () => fallback,
            );

            return matchByLanguage;
          },
          // The whole app in one boundary a dialog's frost can be captured
          // from (see FrozenFrost).
          // The screensaver outermost: over every page, sheet and overlay.
          builder: (context, child) => ScreensaverHost(child: FrozenFrost.scope(
              child: AndroidBackOwner(
              child: MediaQueryScaler(
            child: LocalizationContextWrapper(
              child: PipLifecycleController(
                // Above the navigator so the title-bar strip stays draggable
                // while modals (cast picker, dialogs) are open.
                child: WindowDragStrip(
                  // App-wide back: the mouse's back button and backspace used
                  // to be handled inside the navigation body, which wrapped
                  // every page while details and settings were children of the
                  // same router. They are the root's own pages now, so the
                  // handler has to sit above the router instead - and takes the
                  // root router explicitly, having no router scope of its own.
                  child: BackIntentDpad(
                    // The pop itself is recorded by NavigationHistoryObserver,
                    // so every way of going back feeds the forward history,
                    // not just this button. The page on top, wherever it is:
                    // one opened on a tab is on the tab's own navigator,
                    // which the root's own pop would go straight past.
                    onBack: autoRouter.maybePopTop,
                    onForward: () => ref.read(navigationHistoryProvider).goForward(autoRouter),
                    // Every bottom sheet closes on a pull down past its top.
                    child: SheetOverscrollDismiss(
                      // The app's on-screen keyboard floats over all of it,
                      // lifting it when a field would be covered.
                      child: KeyboardHost(
                      child: Stack(
                        children: [
                          // The side bar over the pages that are not Home -
                          // always the same wrapper, whether or not the bar
                          // is up, so the navigator inside it is never rebuilt.
                          PersistentNavigationChrome(
                            router: autoRouter,
                            child: child ?? Container(),
                          ),
                          // An Overlay of its own: this sits above the
                          // navigator, whose Overlay is the only one the app
                          // has, and the mini bar's volume control unrolls
                          // its slider into an OverlayPortal. Over a details
                          // page, hovering the volume button found no Overlay
                          // and the bar failed to build.
                          Overlay(
                            initialEntries: [
                              OverlayEntry(builder: (_) => MinimizedPlayerOverlay(router: autoRouter)),
                            ],
                          ),
                          WindowChromeOverlay(router: autoRouter),
                        ],
                      ),
                      ),
                    ),
                  ),
                ),
              ),
              currentLocale: language,
            ),
            enable: ref.read(argumentsStateProvider).leanBackMode,
          )))),
          debugShowCheckedModeBanner: false,
          darkTheme: amoledOverwrite == null
              ? darkTheme
              : darkTheme.copyWith(
                  scaffoldBackgroundColor: amoledOverwrite,
                  cardColor: amoledOverwrite,
                  canvasColor: amoledOverwrite,
                  colorScheme: darkTheme.colorScheme.copyWith(
                    surface: amoledOverwrite,
                    surfaceContainerHighest: amoledOverwrite,
                    surfaceContainerLow: amoledOverwrite,
                  ),
                ),
          themeMode: themeMode,
          routerConfig: autoRouter.config(
            deepLinkBuilder: (deepLink) {
              // In a browser, every link after the first is a step through the
              // browser's own history: its back and forward buttons, the
              // mouse's side buttons, and the app's own back, which goes through
              // it too. That history cannot hold the tabs' separate stacks, and
              // following its addresses reopened the details page that was just
              // left (each one re-routes to /details), so the step is answered
              // the way the app answers back and forward everywhere else.
              if (kIsWeb && !deepLink.initial) {
                if (lastWebHistoryStepWasForward()) {
                  ref.read(navigationHistoryProvider).goForward(autoRouter);
                } else {
                  unawaited(autoRouter.maybePopTop());
                }
                return DeepLink.none;
              }
              return deepLinkBuilder(deepLink.uri);
            },
            navigatorObservers: () => [
              NavigationHistoryObserver(ref.read(navigationHistoryProvider)),
              // How far the open modals dim, for the chrome above the pages
              // that no barrier reaches (see ModalDimmed).
              ref.read(modalDimProvider).observer(),
            ],
          ),
        ),
      ),
    );
  }
}
