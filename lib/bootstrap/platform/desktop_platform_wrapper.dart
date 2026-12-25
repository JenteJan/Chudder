import 'dart:async';
import 'dart:developer';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smtc_windows/smtc_windows.dart' if (dart.library.html) 'package:chudder/stubs/web/smtc_web.dart';
import 'package:window_manager/window_manager.dart';

import 'package:chudder/bootstrap/platform/base_app_wrapper.dart';
import 'package:chudder/logic/application_menu.dart';
import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/providers/cast_provider.dart';
import 'package:chudder/providers/navigation_history_provider.dart';
import 'package:chudder/util/app_in_use.dart';
import 'package:chudder/util/application_info.dart';
import 'package:chudder/util/background_priority.dart';
import 'package:chudder/util/held_settings_store.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/src/application_menu.g.dart';
import 'package:chudder/util/mac_mouse_cursors.dart';
import 'package:chudder/util/macos_window_helpers.dart';
import 'package:chudder/util/trackpad_navigation.dart';
import 'package:chudder/util/window_helper.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';

class DesktopAppWrapper extends BaseAppWrapper {
  const DesktopAppWrapper({super.key, required super.builder});

  @override
  ConsumerState<DesktopAppWrapper> createState() => _DesktopAppWrapperState();
}

class _DesktopAppWrapperState extends BaseAppWrapperState<DesktopAppWrapper> with WindowListener {
  @override
  Future<void> platformInit() async {
    if (defaultTargetPlatform == TargetPlatform.windows) {
      // The media keys and the taskbar's media controls come through it, and
      // nothing else does: when it cannot start (its library missing or
      // refused), the window still has to come up, without them. It threw
      // out of here and the rest of the window's setup never ran.
      try {
        await SMTCWindows.initialize();
      } catch (error, stack) {
        log('Windows media controls unavailable: $error', stackTrace: stack);
        MediaControlsWrapper.useSystemMediaSession = false;
      }
      // Behind a game, Chudder steps aside: a lower priority, and efficiency
      // mode while nothing plays, so the game gets the cores and the boost.
      appInUse.addListener(_applyStanding);
      ref.listenManual(mediaPlaybackProvider.select((value) => value.playing), (_, _) => _applyStanding());
      _applyStanding();
    }

    ApplicationMenu.setUp(ApplicationMenuImp());

    // `window_manager` and `macos_window_utils` are initialised in
    // `bootstrapApplication`, before the first frame; see `_initializeWindow`.
    windowManager.addListener(this);
    // Closing waits for the stop report: see [onWindowClose]. On macOS a
    // closed window is not a quit, and the app's own quit goes elsewhere.
    if (defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux) {
      await windowManager.setPreventClose(true);
    }
    unawaited(MacMouseCursors.install());
    // The same two actions the mouse's back and forward buttons perform.
    TrackpadNavigation.listen(
      onBack: () => autoRouter.maybePopTop(),
      onForward: () => ref.read(navigationHistoryProvider).goForward(autoRouter),
    );

    final clientSettings = ref.read(clientSettingsProvider);
    final startupArguments = ref.read(argumentsStateProvider);
    await windowManager.setupFladderWindowChrome(
      startupArguments,
      clientSettings,
      ref.read(applicationInfoProvider).name,
    );
    await toggleMacTrafficLights(await windowManager.isFullScreen());
  }

  void _applyStanding() => applyProcessStanding(standingFor(
        inUse: appInUse.value,
        playing: ref.read(mediaPlaybackProvider).playing,
      ));

  @override
  void dispose() {
    _rememberSize?.cancel();
    appInUse.removeListener(_applyStanding);
    TrackpadNavigation.stop();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Future<void> onWindowClose() async {
    final player = ref.read(videoPlayerProvider);
    // Closing the app while casting leaves the TV playing (Google's sender
    // checklist); stopping the player here used to send the receiver a Stop.
    // The next start picks the cast back up.
    if (player.isCasting) {
      unawaited(ref.read(castProvider.notifier).leave());
    } else {
      // The window goes at once; the app stays until the server has heard
      // that the film stopped. It used to quit with the report still on its
      // way, and Jellyfin closes a session that has gone quiet itself, five
      // to ten minutes on, at its last position - over whatever was watched
      // on another device meanwhile.
      await windowManager.hide();
      await player.stop();
      await player.flushReports().timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    ref.read(clientSettingsProvider.notifier).closeDirectory();
    super.onWindowClose();
    // The volume as it was left, too.
    await HeldSettingsStore.flushInstalled();
    if (await windowManager.isPreventClose()) await windowManager.destroy();
  }

  /// The size the window is remembered at for the next start, saved once it
  /// has stopped changing. Saved on every step of a drag, as it was, each
  /// step asked the window for its size and changed the settings - and with
  /// them everything that watches them - while the window was being resized.
  Timer? _rememberSize;

  @override
  void onWindowResize() {
    _rememberSize?.cancel();
    _rememberSize = Timer(const Duration(milliseconds: 500), _saveWindowSize);
    super.onWindowResize();
  }

  @override
  void onWindowResized() {
    _rememberSize?.cancel();
    unawaited(_saveWindowSize());
    super.onWindowResized();
  }

  Future<void> _saveWindowSize() async {
    if (!mounted) return;
    final size = await windowManager.getSize();
    if (!mounted) return;
    ref.read(clientSettingsProvider.notifier).setWindowSize(size);
  }

  @override
  void onWindowEnterFullScreen() {
    unawaited(toggleMacTrafficLights(true));
    super.onWindowEnterFullScreen();
  }

  @override
  void onWindowLeaveFullScreen() {
    unawaited(toggleMacTrafficLights(false));
    super.onWindowLeaveFullScreen();
  }
}
