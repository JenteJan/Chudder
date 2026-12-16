import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/screens/live_tv/live_tv_guide.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/empty_state.dart';
@RoutePage()
class LiveTvScreen extends ConsumerStatefulWidget {
  final String viewId;
  const LiveTvScreen({
    @QueryParam() this.viewId = "",
    super.key,
  });

  @override
  ConsumerState<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends ConsumerState<LiveTvScreen> {
  final ScrollController _horizontalScrollController = ScrollController();

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveTvProvider);

    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(8.0).add(AdaptiveLayout.adaptivePadding(context)),
        // A spinner only while the channels are on their way: one that kept
        // turning was all a server without channels ever showed.
        child: switch (contentStateOf(
          isEmpty: state.channels.isEmpty,
          loading: !state.channelsLoaded,
          failed: state.channelsFailed,
        )) {
          ContentState.loading => const Center(child: LookSpinner()),
          ContentState.error => EmptyState(
              icon: IconsaxPlusLinear.danger,
              title: context.localized.error,
              actions: [
                EmptyStateAction(
                  label: context.localized.retry,
                  icon: IconsaxPlusLinear.refresh,
                  onTap: () => ref.read(liveTvProvider.notifier).fetchDashboard(),
                ),
              ],
            ),
          ContentState.empty => EmptyState(icon: IconsaxPlusLinear.monitor, title: context.localized.noItemsToShow),
          ContentState.content => Padding(
                padding: MediaQuery.paddingOf(context),
                child: Column(
                  spacing: 16,
                  children: [
                    // The page title as the other pages set theirs: on the
                    // left, beside the way back.
                    Row(
                      spacing: 8,
                      children: [
                        LookIconButton(
                          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                          onTap: () => Navigator.of(context).maybePop(),
                          icon: const BackButtonIcon(),
                        ),
                        Expanded(
                          child: Text(
                            context.localized.liveTV,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      spacing: 6,
                      children: [
                        // Two actions, not a choice of two: "Now" as the
                        // main action read as a chosen filter beside Refresh.
                        LookButton(
                          role: LookRole.secondary,
                          icon: const Icon(IconsaxPlusLinear.clock),
                          onTap: () {
                            _horizontalScrollController.animateTo(
                              0,
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeInOut,
                            );
                          },
                          child: Text(context.localized.now),
                        ),
                        LookButton(
                          role: LookRole.secondary,
                          icon: const Icon(IconsaxPlusLinear.refresh),
                          onTap: () {
                            ref.read(liveTvProvider.notifier).fetchDashboard();
                          },
                          child: Text(context.localized.refresh),
                        ),
                      ],
                    ),
                    Expanded(
                      child: LiveTvGuide(
                        horizontalScrollController: _horizontalScrollController,
                        onProgramSelected: (program, channel) async {
                          await showDefaultAlertDialog(
                            // A question, not a deletion: the main action, not the red one.
                            danger: false,
                            context,
                            context.localized.switchChannel,
                            context.localized.switchChannelDesc(program.name, channel.name),
                            (currentContext) async {
                              Navigator.of(currentContext).pop();
                              program.channel.play(context, ref);
                            },
                            context.localized.watch,
                            (currentContext) async {
                              Navigator.of(currentContext).pop();
                            },
                            context.localized.decline,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
        },
      ),
    );
  }
}
