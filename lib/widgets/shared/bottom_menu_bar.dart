import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/media_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_player_bar.dart';
import 'package:chudder/widgets/navigation_scaffold/components/floating_video_window.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

class BottomMenuBar extends ConsumerWidget {
  final List<ItemAction> actions;
  final FloatingActionButton? fabAction;
  final bool combined;
  final bool extended;
  final bool sticky;
  const BottomMenuBar({
    super.key,
    required this.actions,
    this.fabAction,
    this.combined = false,
    this.extended = true,
    this.sticky = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final playerState = ref.watch(mediaPlaybackProvider.select((value) => value.state));

    final alignment =
        AdaptiveLayout.of(context).viewSize <= ViewSize.phone ? MainAxisAlignment.center : MainAxisAlignment.end;

    final bottomViewPadding = MediaQuery.viewPaddingOf(context).bottom;

    final showPlayerBar = playerState == VideoPlayerState.minimized && !useFloatingVideoWindow(context, ref);

    final calculatedBottomViewPadding =
        showPlayerBar ? floatingPlayerHeight(context) + bottomViewPadding : bottomViewPadding;

    final actionButton = fabAction != null
        ? Theme(
            data: theme.copyWith(
              floatingActionButtonTheme: FloatingActionButtonThemeData(
                backgroundColor: ButtonLookData.of(context).mainButton.fill,
                foregroundColor: ButtonLookData.of(context).mainButton.content,
                elevation: 0,
                shape: FladderTheme.defaultShape,
              ),
            ),
            child: fabAction!,
          )
        : null;

    return Padding(
      padding: const EdgeInsets.all(16).add(AdaptiveLayout.adaptivePadding(context)).add(
            EdgeInsets.only(bottom: calculatedBottomViewPadding),
          ),
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: alignment,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            Flexible(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 300),
                opacity: !combined && !(extended || sticky) ? 0.0 : 1.0,
                // The look's own surface: frosted glass with its hairline,
                // spotlight's container, classic's raised panel. It was the
                // page's opaque surface in every look, a slab over the
                // posters. Held open (sticky) it keeps classic's tint and the
                // accent edge that says so.
                child: Container(
                  foregroundDecoration: sticky
                      ? BoxDecoration(
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(color: theme.colorScheme.primary, width: 2),
                        )
                      : null,
                  child: LookPanel(
                    radius: BorderRadius.circular(28),
                    padding: const EdgeInsets.all(8),
                    color: sticky ? theme.colorScheme.primaryContainer : null,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: AnimatedFadeSize(
                              duration: const Duration(milliseconds: 250),
                              alignment: Alignment.centerRight,
                              child: extended || sticky
                                  ? Row(
                                      children: [...actions.reversed.map((e) => e.toButton())],
                                    )
                                  : const SizedBox.shrink(key: ValueKey('empty')),
                            ),
                          ),
                        ),
                        if (actionButton != null && combined)
                          SizedBox.square(
                            dimension: 48,
                            child: actionButton,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (actionButton != null && !combined)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.0),
                child: actionButton,
              ),
          ],
        ),
      ),
    );
  }
}
