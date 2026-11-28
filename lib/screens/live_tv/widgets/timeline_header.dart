import 'package:flutter/material.dart';

import 'package:chudder/screens/live_tv/widgets/guide_constants.dart';
import 'package:chudder/util/localization_helper.dart';

class TimelineHeader extends StatelessWidget {
  final ScrollController horizontalScrollController;
  final DateTime startDate;
  final DateTime endDate;
  final List<DateTime> timeLabels;
  final double timelineWidth;
  final DateTime now;
  final double nowLeft;
  final double timeLineTopPadding;

  const TimelineHeader({
    required this.horizontalScrollController,
    required this.startDate,
    required this.endDate,
    required this.timeLabels,
    required this.timelineWidth,
    required this.now,
    required this.nowLeft,
    required this.timeLineTopPadding,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final metrics = GuideMetrics.of(context);
    final tick = Theme.of(context).colorScheme.onSurface.withAlpha(50);
    return SizedBox(
      height: timeLineTopPadding,
      child: Row(
        children: [
          SizedBox(width: metrics.channelColumn),
          Expanded(
            child: SingleChildScrollView(
              controller: horizontalScrollController,
              scrollDirection: Axis.horizontal,
              physics: const ClampingScrollPhysics(),
              child: SizedBox(
                width: timelineWidth,
                height: timeLineTopPadding,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (final t in timeLabels.where((t) => t.isAfter(startDate))) ...[
                      PositionedDirectional(
                        start: metrics.widthOf(t.difference(startDate)).clamp(0.0, timelineWidth),
                        bottom: 0,
                        child: Container(width: 2, height: timeLineTopPadding / 2, color: tick),
                      ),
                      PositionedDirectional(
                        start: metrics.widthOf(t.difference(startDate)).clamp(0.0, timelineWidth) + 6,
                        bottom: 4,
                        child: Text(
                          context.localized.formattedTime(t),
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
