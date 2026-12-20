import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/playback/direct_playback_model.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/models/playback/transcode_playback_model.dart';
import 'package:chudder/providers/syncplay/syncplay_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/default_title_bar.dart';
import 'package:chudder/l10n/generated/app_localizations.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/local_file_access.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/full_screen_helpers/full_screen_wrapper.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

/// The hint under the error for a file on this device, by why it did not
/// play: [failure] is what reading it said, null when it reads fine (so the
/// file itself would not play).
String localFileErrorHint(AppLocalizations l10n, LocalReadFailure? failure) => switch (failure) {
      LocalReadFailure.missing => l10n.playerErrorFileMissing,
      LocalReadFailure.noAccess => l10n.playerErrorFileNoAccess,
      LocalReadFailure.failed || null => l10n.playerErrorFileUnplayable,
    };

/// In place of the player's controls once the item could not be played and
/// nothing more will be tried (see VideoPlayerNotifier): what went wrong, a
/// way out and, where it can help, another try. A remote starts on the try,
/// and Back leaves as Close does.
class PlayerErrorView extends ConsumerWidget {
  const PlayerErrorView({super.key});

  static const retryKey = Key('PlayerErrorRetry');
  static const closeKey = Key('PlayerErrorClose');

  /// Stops the item and leaves the player: nothing is left to play, so it
  /// goes to no minimized player either.
  static void close(BuildContext context, WidgetRef ref) {
    ref.read(isVideoPlayerRouteOpenProvider.notifier).state = false;
    // As the controls' close does: a Mac keeps its full screen.
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer &&
        AdaptiveLayout.of(context).isDesktop &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      fullScreenHelper.closeFullScreen(ref.read);
    }
    ref.read(videoPlayerProvider).stop();
    // In a group the model is let go of as the controls' close does, so no
    // floating player stays behind for the group to resume.
    if (ref.read(isSyncPlayActiveProvider)) ref.read(playBackModel.notifier).update((_) => null);
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(playBackModel);
    // Watched for the rebuild; the notifier has the rule.
    ref.watch(isSyncPlayActiveProvider);
    final canRetry = ref.read(videoPlayerProvider.notifier).canRetryAfterError;
    final hint = switch (model) {
      // Why a file on this device did not play: gone, out of reach, or there
      // but not playable. Asked once more now, as the error shows.
      LocalPlaybackModel local => localFileErrorHint(
          context.localized,
          ref.read(localFileAccessProvider).probeFileSync(local.media?.url ?? local.entry.path),
        ),
      DirectPlaybackModel _ || TranscodePlaybackModel _ => context.localized.playerErrorStream,
      _ => null,
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close(context, ref);
      },
      child: ColoredBox(
        color: Colors.black54,
        child: Stack(
          children: [
            Positioned.fill(
              child: FocusTraversalGroup(
                child: EmptyState(
                  icon: IconsaxPlusLinear.danger,
                  title: context.localized.playerErrorPlaying,
                  hint: hint,
                  actions: [
                    if (canRetry)
                      EmptyStateAction(
                        buttonKey: retryKey,
                        label: context.localized.retry,
                        icon: IconsaxPlusLinear.refresh,
                        primary: true,
                        autofocus: true,
                        onTap: () => ref.read(videoPlayerProvider.notifier).retryAfterError(),
                      ),
                    EmptyStateAction(
                      buttonKey: closeKey,
                      label: context.localized.close,
                      icon: LookCloseButton.glyph,
                      primary: !canRetry,
                      autofocus: !canRetry,
                      onTap: () => close(context, ref),
                    ),
                  ],
                ),
              ),
            ),
            // The window's own bar, which comes with the controls otherwise.
            const Align(alignment: Alignment.topCenter, child: DefaultTitleBar()),
          ],
        ),
      ),
    );
  }
}
