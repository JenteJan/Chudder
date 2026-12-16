import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/arguments_provider.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/provider_reader.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_helper_desktop.dart'
    if (dart.library.html) 'package:chudder/widgets/full_screen_helpers/full_screen_helper_web.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

final FullScreenHelper fullScreenHelper = FullScreenHelper.instantiate();

/// What the window is doing, as last read from the window itself.
enum WindowMode {
  normal,
  maximized,
  fullScreen,
  minimized,
}

/// The one place the app learns what the window is doing.
///
/// Every surface that shows the window's state - the player's full-screen
/// button, the title bar's maximise button, the drag strip - reads this, and
/// only [fullScreenHelper] writes it, after reading the window back. They used
/// to keep copies of their own, fed by `window_manager`'s events, and the copies
/// drifted: that plugin stops reporting maximise and unmaximise for good after
/// a round trip through full screen from a maximised window, and full screen
/// of our own making it never reports at all.
final windowModeProvider = NotifierProvider<_WindowModeNotifier, WindowMode>(_WindowModeNotifier.new);

/// Mirrors [FullScreenWrapper.mode]. The value is set as it changes, not
/// rebuilt later: a rebuild is scheduled on a timer of Riverpod's own.
class _WindowModeNotifier extends Notifier<WindowMode> {
  @override
  WindowMode build() {
    final mode = fullScreenHelper.mode;
    void update() => state = mode.value;
    mode.addListener(update);
    ref.onDispose(() => mode.removeListener(update));
    return mode.value;
  }
}

/// Every change to the window's mode goes through here.
///
/// Implementations run one change at a time, each to completion, and publish
/// the window's real state after it. Two changes that overlapped used to race:
/// leaving full screen and maximising at once brought the window back
/// maximised with the full-screen frame, its title bar off the top of the
/// screen.
abstract class FullScreenWrapper {
  /// The window's mode, kept current from the window itself.
  ValueListenable<WindowMode> get mode;

  /// Leaves full screen if the window is in it, and says whether it was.
  /// [read] is any [ProviderReader]: a widget's, or the app's container's for
  /// work that outlives the widget that started it.
  Future<bool> closeFullScreen(ProviderReader read);
  Future<void> toggleFullScreen(ProviderReader read);

  /// The title bar's maximise button and a double click on the caption. In
  /// full screen it only leaves full screen.
  Future<void> toggleMaximized();

  /// The title bar's minimise button. Leaves full screen first.
  Future<void> minimize();
}

class FullScreenButton extends ConsumerWidget {
  const FullScreenButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(argumentsStateProvider.select((value) => value.htpcMode))) return const SizedBox.shrink();
    final fullScreen = ref.watch(windowModeProvider) == WindowMode.fullScreen;
    final icon = Icon(fullScreen ? IconsaxPlusLinear.screenmirroring : IconsaxPlusLinear.maximize_4);
    // In a player it is one of the player's controls, drawn as they are.
    if (PlayerControlPlace.maybeOf(context) != null) {
      return PlayerIconButton(
        tooltip: context.localized.fullScreen,
        onPressed: () => fullScreenHelper.toggleFullScreen(ref.read),
        icon: icon,
      );
    }
    return LookIconButton(
      tooltip: context.localized.fullScreen,
      onTap: () => fullScreenHelper.toggleFullScreen(ref.read),
      icon: icon,
    );
  }
}
