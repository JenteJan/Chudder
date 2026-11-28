import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/screens/live_tv/widgets/channel_row.dart';
import 'package:chudder/screens/live_tv/widgets/guide_constants.dart';
import 'package:chudder/screens/live_tv/widgets/timeline_header.dart';
import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/localization_helper.dart';

class LiveTvGuide extends ConsumerStatefulWidget {
  final ChannelModel? currentChannel;
  final ChannelProgram? selectedProgram;
  final ScrollController horizontalScrollController;
  final Function(ChannelProgram program, ChannelModel channel)? onProgramSelected;
  final Function(ChannelProgram program, ChannelModel channel)? onLongPressProgram;
  const LiveTvGuide({
    this.currentChannel,
    this.selectedProgram,
    required this.horizontalScrollController,
    this.onProgramSelected,
    this.onLongPressProgram,
    super.key,
  });

  @override
  ConsumerState<LiveTvGuide> createState() => _LiveTvGuideState();
}

class _LiveTvGuideState extends ConsumerState<LiveTvGuide> {
  final ScrollController _verticalScrollController = ScrollController();
  final List<ScrollController> _channelScrollControllers = [];
  bool _isSyncingScroll = false;

  String? _lastScrolledChannelId;
  Timer? _nowTimer;

  @override
  void initState() {
    super.initState();
    widget.horizontalScrollController.addListener(_onHorizontalScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeScrollToSelection());
    _startNowTimer();
  }

  void _startNowTimer() {
    _nowTimer?.cancel();
    final now = DateTime.now();
    final nextMinute = DateTime(now.year, now.month, now.day, now.hour, now.minute).add(const Duration(minutes: 1));
    final initialDelay = nextMinute.difference(now);
    _nowTimer = Timer(initialDelay, () {
      if (!mounted) return;
      setState(() {});
      _nowTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() {});
      });
    });
  }

  @override
  void dispose() {
    widget.horizontalScrollController.removeListener(_onHorizontalScroll);
    for (var controller in _channelScrollControllers) {
      controller.dispose();
    }
    _verticalScrollController.dispose();
    _nowTimer?.cancel();
    super.dispose();
  }

  void _onHorizontalScroll() {
    if (_isSyncingScroll) return;
    _syncScrollPositions(widget.horizontalScrollController);
  }

  void _syncScrollPositions(ScrollController source, {bool animate = false}) {
    if (_isSyncingScroll) return;
    _isSyncingScroll = true;
    final offset = source.offset;

    final allControllers = [widget.horizontalScrollController, ..._channelScrollControllers];

    for (var controller in allControllers) {
      if (controller != source && controller.hasClients && controller.offset != offset) {
        if (animate) {
          controller.animateTo(offset, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
        } else {
          controller.jumpTo(offset);
        }
      }
    }
    _isSyncingScroll = false;
  }

  @override
  void didUpdateWidget(covariant LiveTvGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentChannel?.id != widget.currentChannel?.id ||
        oldWidget.selectedProgram?.id != widget.selectedProgram?.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeScrollToSelection());
    }
  }

  void _maybeScrollToSelection() {
    final state = ref.read(liveTvProvider);
    final channels = state.channels;

    if (widget.currentChannel == null) return;

    final channelIndex = channels.indexWhere((c) => c.id == widget.currentChannel!.id);
    if (channelIndex >= 0 && _lastScrolledChannelId != widget.currentChannel!.id) {
      final target = channelIndex * GuideMetrics.of(context).rowHeight;
      if (_verticalScrollController.hasClients) {
        _verticalScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
      _lastScrolledChannelId = widget.currentChannel!.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveTvProvider);
    final metrics = GuideMetrics.of(context);
    final colors = Theme.of(context).colorScheme;

    final channels = state.channels;

    final startDate = state.startDate;
    final endDate = state.endDate;

    final now = DateTime.now();
    final timelineWidth = metrics.widthOf(endDate.difference(startDate));
    final nowLeft = metrics.widthOf(now.difference(startDate)).clamp(0.0, timelineWidth);

    const timeLineTopPadding = GuideConstants.rulerHeight;

    final timeLabels = _generateTimeLabels(startDate, endDate, 30);

    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8.0)),
      width: double.infinity,
      child: Stack(
        children: [
          // The now line runs only between the rows, behind the programmes:
          // drawn over them it struck through their titles and times, and
          // glass's see-through cells let it through just the same.
          AnimatedBuilder(
            animation: Listenable.merge([widget.horizontalScrollController, _verticalScrollController]),
            builder: (context, child) {
              final scrollOffset = widget.horizontalScrollController.hasClients
                  ? widget.horizontalScrollController.offset
                  : 0.0;
              final start = (metrics.channelColumn + nowLeft - scrollOffset);
              final lineStart = start.clamp(metrics.channelColumn, metrics.channelColumn + timelineWidth);
              return IgnorePointer(
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _NowLinePainter(
                    x: Directionality.of(context) == TextDirection.rtl ? null : lineStart.toDouble(),
                    xFromEnd: Directionality.of(context) == TextDirection.rtl ? lineStart.toDouble() : null,
                    top: timeLineTopPadding + 1,
                    rowHeight: metrics.rowHeight,
                    gap: GuideConstants.padding,
                    rows: channels.length,
                    scroll: _verticalScrollController.hasClients ? _verticalScrollController.offset : 0,
                    color: colors.primary.withAlpha(220),
                  ),
                ),
              );
            },
          ),
          Column(
            children: [
              TimelineHeader(
                horizontalScrollController: widget.horizontalScrollController,
                startDate: startDate,
                endDate: endDate,
                timeLabels: timeLabels,
                timelineWidth: timelineWidth,
                now: now,
                nowLeft: nowLeft,
                timeLineTopPadding: timeLineTopPadding,
              ),
              Container(
                height: 1,
                width: double.infinity,
                color: Theme.of(context).colorScheme.onSurface.withAlpha(50),
              ),
              Expanded(
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  controller: _verticalScrollController,
                  itemCount: channels.length,
                  itemBuilder: (context, index) {
                    while (_channelScrollControllers.length <= index) {
                      final controller = ScrollController();
                      controller.addListener(() {
                        if (_isSyncingScroll) return;
                        _syncScrollPositions(controller);
                      });
                      _channelScrollControllers.add(controller);
                    }

                    final channel = channels[index];
                    final selected = channel.id == widget.currentChannel?.id;
                    return RepaintBoundary(
                      child: SizedBox(
                        height: metrics.rowHeight,
                        child: Row(
                          children: [
                            SizedBox(
                              width: metrics.channelColumn,
                              height: metrics.rowHeight,
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  top: GuideConstants.padding,
                                  end: GuideConstants.padding * 2,
                                ),
                                child: _ChannelLabel(channel: channel, selected: selected, compact: metrics.compact),
                              ),
                            ),
                            Expanded(
                              child: SingleChildScrollView(
                                controller: _channelScrollControllers[index],
                                scrollDirection: Axis.horizontal,
                                physics: const ClampingScrollPhysics(),
                                child: SizedBox(
                                  width: timelineWidth,
                                  height: metrics.rowHeight,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      ChannelRow(
                                        channel: channel,
                                        selectedProgram: widget.selectedProgram,
                                        onProgramSelected: (program) =>
                                            widget.onProgramSelected?.call(program, channel),
                                        onLongPressProgram: (program) =>
                                            widget.onLongPressProgram?.call(program, channel),
                                        timelineStart: startDate,
                                        scrollToPosition: (value) {
                                          if (value < 0) value = 0;
                                          _isSyncingScroll = true;
                                          final offset = value;

                                          final allControllers = [
                                            widget.horizontalScrollController,
                                            ..._channelScrollControllers,
                                          ];

                                          for (var controller in allControllers) {
                                            if (controller.hasClients) {
                                              controller.animateTo(
                                                offset,
                                                duration: const Duration(milliseconds: 300),
                                                curve: Curves.easeInOut,
                                              );
                                            }
                                          }

                                          Future.delayed(const Duration(milliseconds: 300), () {
                                            _isSyncingScroll = false;
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
          AnimatedBuilder(
            animation: widget.horizontalScrollController,
            builder: (context, child) {
              final scrollOffset = widget.horizontalScrollController.hasClients
                  ? widget.horizontalScrollController.offset
                  : 0.0;
              final start = (metrics.channelColumn + nowLeft - scrollOffset);
              final lineStart = start.clamp(metrics.channelColumn, metrics.channelColumn + timelineWidth);
              final bubbleStart = (start - 24).clamp(metrics.channelColumn, metrics.channelColumn + timelineWidth);
              return Stack(
                children: [
                  PositionedDirectional(
                    start: bubbleStart,
                    top: 0,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 4.0),
                        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(4.0)),
                        child: Text(
                          context.localized.formattedTime(now),
                          style: Theme.of(
                            context,
                          ).textTheme.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ),
                  // A tick under the time, down to the rows: the line itself
                  // runs behind them.
                  PositionedDirectional(
                    start: lineStart - 1,
                    top: 0,
                    height: timeLineTopPadding + 1,
                    child: IgnorePointer(child: Container(width: 2, color: colors.primary.withAlpha(200))),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

List<DateTime> _generateTimeLabels(DateTime start, DateTime end, int intervalMinutes) {
  DateTime alignToInterval(DateTime dt) {
    final minutes = dt.hour * 60 + dt.minute;
    final aligned = (minutes ~/ intervalMinutes) * intervalMinutes;
    return DateTime(dt.year, dt.month, dt.day).add(Duration(minutes: aligned));
  }

  final labels = <DateTime>[];
  for (
    var t = alignToInterval(start);
    t.isBefore(end.add(const Duration(minutes: 1)));
    t = t.add(Duration(minutes: intervalMinutes))
  ) {
    labels.add(t);
  }
  return labels;
}

/// A channel at the head of its row: its logo, and beside it its name where
/// there is room for one (on a phone the logo alone, so the guide keeps the
/// width). The one playing wears the look's selected fill.
class _ChannelLabel extends StatelessWidget {
  const _ChannelLabel({required this.channel, required this.selected, required this.compact});

  final ChannelModel channel;
  final bool selected;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final colors = Theme.of(context).colorScheme;
    final glass = look.look == ButtonLook.glass;
    final logo = channel.images?.primary != null
        ? FladderImage(image: channel.images?.primary, fit: BoxFit.contain)
        : const Icon(IconsaxPlusLinear.monitor);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected
            ? look.selectedFill
            : glass
            ? colors.onSurface.withValues(alpha: 0.07)
            : colors.surfaceContainer,
        borderRadius: lookCardRadius(context),
        border: glass && !selected ? Border.all(color: colors.onSurface.withValues(alpha: 0.12)) : null,
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: compact
            ? Center(child: logo)
            : Row(
                spacing: 10,
                children: [
                  AspectRatio(aspectRatio: 1, child: logo),
                  Expanded(
                    child: Text(
                      channel.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: selected ? look.selectedContent : null,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The now line in the gaps between the guide's rows, and nowhere over a
/// programme.
class _NowLinePainter extends CustomPainter {
  const _NowLinePainter({
    required this.x,
    required this.xFromEnd,
    required this.top,
    required this.rowHeight,
    required this.gap,
    required this.rows,
    required this.scroll,
    required this.color,
  });

  final double? x;
  final double? xFromEnd;
  final double top;
  final double rowHeight;
  final double gap;
  final int rows;
  final double scroll;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final left = (x ?? size.width - xFromEnd!) - 1;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, top, size.width, size.height));
    final paint = Paint()..color = color;
    // Each row's cells start [gap] below its top: the line fills that gap,
    // and the one after the last row.
    for (var row = 0; row <= rows; row++) {
      final y = top + row * rowHeight - scroll;
      if (y > size.height) break;
      if (y + gap < top) continue;
      canvas.drawRect(Rect.fromLTWH(left, y, 2, gap), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_NowLinePainter old) =>
      old.x != x ||
      old.xFromEnd != xFromEnd ||
      old.top != top ||
      old.rowHeight != rowHeight ||
      old.rows != rows ||
      old.scroll != scroll ||
      old.color != color;
}
