import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/providers/items/channel_details_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/details_screens/components/channel_program_item.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/screens/shared/detail_scaffold.dart';
import 'package:chudder/screens/shared/media/components/media_play_button.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/item_base_model/item_base_model_extensions.dart';
import 'package:chudder/util/item_base_model/play_item_helpers.dart';
import 'package:chudder/util/router_extension.dart';
import 'package:chudder/widgets/shared/selectable_icon_button.dart';

class ChannelDetailScreen extends ConsumerStatefulWidget {
  final ChannelModel item;
  const ChannelDetailScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _ChannelDetailScreenState();
}

class _ChannelDetailScreenState extends ConsumerState<ChannelDetailScreen> {
  ChannelDetailsProvider get providerInstance => channelDetailsProvider(widget.item.id);

  List<ChannelProgram>? _rowsMadeFrom;
  List<_GuideRow> _rows = const [];

  /// The guide in lines, sorted into days once for each answer rather than in
  /// every build of the page.
  List<_GuideRow> _rowsOf(ChannelModel channel) {
    if (!identical(_rowsMadeFrom, channel.programs)) {
      _rowsMadeFrom = channel.programs;
      _rows = [
        for (final day in channel.programsMap.entries) ...[
          (day: day.key, program: null),
          for (final program in day.value) (day: null, program: program),
        ],
      ];
    }
    return _rows;
  }

  @override
  Widget build(BuildContext context) {
    final channel = ref.watch(providerInstance);
    final wrapAlignment =
        AdaptiveLayout.viewSizeOf(context) != ViewSize.phone ? WrapAlignment.start : WrapAlignment.center;

    return DetailScaffold(
      label: channel?.name ?? '',
      item: channel,
      backDrops: channel?.getPosters,
      actions: (context) => channel?.generateActions(
        context,
        ref,
        exclude: {
          ItemActions.openShow,
          ItemActions.details,
        },
        onDeleteSuccesFully: (item) {
          if (context.mounted) {
            context.router.popBack();
          }
        },
      ),
      onRefresh: () async => await ref.read(providerInstance.notifier).fetchDetails(widget.item.id),
      // All of it in the slivers: one surface under the header and the guide,
      // and the programmes built as they scroll in. A week of guide is a few
      // hundred of them, and in one column the page built every one, with the
      // picture behind its closed panel, before it could show the first.
      content: (context, padding) => const SizedBox(width: double.infinity),
      slivers: (context, padding) => [
        if (channel != null)
          DecoratedSliver(
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface.withAlpha(175)),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: DetailColumnClip(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 64).add(padding),
                      child: OverviewHeader(
                        name: channel.name,
                        image: channel.images?.copyWith(
                          logo: () => channel.images?.primary,
                        ),
                        mainButton: MediaPlayButton(
                          //Remove programs when playing channel to avoid progress report
                          item: channel.withoutProgress(),
                          onPressed: (restart) {
                            channel.play(context, ref);
                          },
                        ),
                        minHeight: 50,
                        centerButtons: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: wrapAlignment,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SelectableIconButton(
                              onPressed: () async {
                                await ref
                                    .read(userProvider.notifier)
                                    .setAsFavorite(!channel.userData.isFavourite, channel.id);
                              },
                              selected: channel.userData.isFavourite,
                              selectedIcon: IconsaxPlusBold.heart,
                              icon: IconsaxPlusLinear.heart,
                            ),
                            SelectableIconButton(
                              onPressed: () async {
                                await showItemActionsSheet(
                                  context,
                                  ref,
                                  channel,
                                  // Not "show details": this is the page it opens.
                                  actions: channel.generateActions(context, ref, exclude: const {ItemActions.details}),
                                );
                              },
                              selected: false,
                              icon: IconsaxPlusLinear.more,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: padding,
                  sliver: SliverList.builder(
                    itemCount: _rowsOf(channel).length,
                    itemBuilder: (context, index) => switch (_rowsOf(channel)[index]) {
                      (:final day?, program: _) => _DayHeading(day: day, first: index == 0),
                      (day: _, :final program?) => ChannelProgramItem(key: ValueKey(program.id), program: program),
                      _ => null,
                    },
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                // The surface covers the artwork to the foot of the screen
                // while the guide is still coming, and under a short one.
                SliverLayoutBuilder(
                  builder: (context, constraints) => SliverToBoxAdapter(
                    child: SizedBox(
                      height: math.max(
                        0,
                        constraints.viewportMainAxisExtent -
                            constraints.precedingScrollExtent -
                            MediaQuery.paddingOf(context).bottom,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A line of the channel's guide: the heading of a day, or a programme.
typedef _GuideRow = ({DateTime? day, ChannelProgram? program});

class _DayHeading extends StatelessWidget {
  const _DayHeading({required this.day, required this.first});

  final DateTime day;

  /// The guide's first day, with no day before it to keep clear of.
  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: first ? 12 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              DateFormat.yMMMMd().format(day),
              textAlign: TextAlign.start,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Divider(),
          ],
        ),
      );
}
