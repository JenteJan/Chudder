import 'dart:async';

import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/screens/details_screens/components/overview_header.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

class ChannelProgramItem extends StatefulWidget {
  final ChannelProgram program;

  const ChannelProgramItem({required this.program, super.key});

  @override
  State<ChannelProgramItem> createState() => _ChannelProgramItemState();
}

class _ChannelProgramItemState extends State<ChannelProgramItem> with AutomaticKeepAliveClientMixin {
  bool _expanded = false;

  /// Whether the panel's contents are there: from when it is first opened
  /// until it has closed again. Built behind every closed panel, each
  /// programme of the guide fetched its picture without showing it.
  bool _details = false;

  Timer? _timer;

  /// An open panel stays open when it is scrolled out of view.
  @override
  bool get wantKeepAlive => _expanded;

  @override
  void initState() {
    super.initState();
    _waitForChange();
  }

  @override
  void didUpdateWidget(covariant ChannelProgramItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.program != widget.program) _waitForChange();
  }

  /// Only what is on air changes as the page stands there: its bar moves on
  /// every minute. One still to come waits for its start, and one that has
  /// ended for nothing.
  void _waitForChange() {
    _timer?.cancel();
    _timer = null;
    final now = DateTime.now();
    final untilStart = widget.program.startDate.difference(now);
    final untilEnd = widget.program.endDate.difference(now);
    if (untilEnd.isNegative) return;
    const minute = Duration(minutes: 1);
    final wait = !untilStart.isNegative ? untilStart : (untilEnd < minute ? untilEnd : minute);
    // A little past it, so that it has changed by then.
    _timer = Timer(wait + const Duration(milliseconds: 100), () {
      if (!mounted) return;
      setState(() {});
      _waitForChange();
    });
  }

  void _setExpanded(bool expanded) {
    if (!mounted) return;
    setState(() {
      _expanded = expanded;
      if (expanded) _details = true;
    });
    updateKeepAlive();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _toggle() {
    if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) {
      showBottomSheetPill(
        context: context,
        content: (context, scrollController) => ListView(
          shrinkWrap: true,
          controller: scrollController,
          children: [
            ItemActionButton(
              icon: const Icon(IconsaxPlusBold.record_circle),
              label: Text(context.localized.liveTvRecord),
              action: () {},
            ),
          ].listTileItems(context, useIcons: true),
        ),
      );
    } else {
      _setExpanded(!_expanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final program = widget.program;
    final timeRemainingInPercentage = getTimeRemainingInPercentage(
      program.startDate,
      program.endDate,
    );

    final isActive = timeRemainingInPercentage > 0.0 && timeRemainingInPercentage < 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          FocusButton(
            onTap: _toggle,
            onFocusChanged: (focus) {
              if (focus) {
                context.ensureVisible();
              }
              if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && focus) {
                _setExpanded(true);
              } else if (!focus && _expanded) {
                _setExpanded(false);
              }
            },
            borderRadius: lookCardRadius(context),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: lookCardRadius(context),
                color: Theme.of(context).colorScheme.surfaceContainerLow,
              ),
              child: Column(
                children: [
                  Stack(
                    children: [
                      if (isActive)
                        Positioned.fill(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: timeRemainingInPercentage,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primaryContainer.withAlpha(175),
                                borderRadius: FladderTheme.defaultPosterDecoration.borderRadius,
                              ),
                              foregroundDecoration: FladderTheme.defaultPosterDecoration,
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    program.name,
                                    style: Theme.of(context).textTheme.bodyLarge,
                                  ),
                                ),
                                Text(
                                  "${DateFormat.Hm().format(program.startDate.toLocal())} - ${DateFormat.Hm().format(program.endDate.toLocal())}",
                                  style: Theme.of(context).textTheme.bodySmall,
                                )
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(program.subLabel(context.localized)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeInOut,
                    alignment: Alignment.topCenter,
                    onEnd: () {
                      if (!_expanded && _details) setState(() => _details = false);
                    },
                    child: ConstrainedBox(
                      constraints: _expanded ? const BoxConstraints() : const BoxConstraints(maxHeight: 0),
                      child: _details ? _ProgramDetails(program: program) : const SizedBox(width: double.infinity),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a programme's panel opens to: its picture, overview and rating.
class _ProgramDetails extends StatelessWidget {
  const _ProgramDetails({required this.program});

  final ChannelProgram program;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 12,
            children: [
              if (program.images?.primary != null)
                SizedBox(
                  width: 100,
                  child: Container(
                    decoration: FladderTheme.defaultPosterDecoration,
                    clipBehavior: Clip.hardEdge,
                    child: AspectRatio(
                      aspectRatio: 0.75,
                      child: FladderImage(
                        image: program.images?.primary,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OverviewText(
                      program.overview ?? '',
                      style: Theme.of(context).textTheme.bodyMedium,
                      maxLines: 10,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SimpleLabel(
                      label: Text(program.officialRating),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

double getTimeRemainingInPercentage(DateTime start, DateTime end) {
  final now = DateTime.now().toUtc();
  if (now.isBefore(start.toUtc())) {
    return 0.0;
  } else if (now.isAfter(end.toUtc())) {
    return 1.0;
  } else {
    final totalDuration = end.toUtc().difference(start.toUtc()).inSeconds;
    final elapsedDuration = now.difference(start.toUtc()).inSeconds;
    return elapsedDuration / totalDuration;
  }
}
