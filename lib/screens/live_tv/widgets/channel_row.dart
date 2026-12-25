import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/shared/look_style.dart';
import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/providers/live_tv_provider.dart';
import 'package:chudder/screens/live_tv/widgets/guide_constants.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class ChannelRow extends ConsumerStatefulWidget {
  final ChannelProgram? selectedProgram;
  final ChannelModel channel;
  final DateTime timelineStart;
  final Function(double position) scrollToPosition;
  final Function(ChannelProgram program)? onProgramSelected;
  final Function(ChannelProgram program)? onLongPressProgram;
  const ChannelRow({
    this.selectedProgram,
    required this.channel,
    required this.timelineStart,
    required this.scrollToPosition,
    this.onProgramSelected,
    this.onLongPressProgram,
    super.key,
  });

  @override
  ConsumerState<ChannelRow> createState() => ChannelRowState();
}

class ChannelRowState extends ConsumerState<ChannelRow> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(liveTvProvider.notifier).wantPrograms(widget.channel));
  }

  @override
  void didUpdateWidget(covariant ChannelRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    Future.microtask(() => ref.read(liveTvProvider.notifier).wantPrograms(widget.channel));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Future.microtask(() => ref.read(liveTvProvider.notifier).wantPrograms(widget.channel));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(liveTvProvider);
    final metrics = GuideMetrics.of(context);
    final channel = state.channels.firstWhere((c) => c.id == widget.channel.id, orElse: () => widget.channel);
    final cellHeight = metrics.rowHeight - GuideConstants.padding;

    if (state.loadingChannelIds.contains(channel.id)) {
      return const Center(child: LookSpinner());
    }

    if (channel.programs.isEmpty) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.only(top: GuideConstants.padding),
          child: FocusButton(
            onTap: () {},
            borderRadius: lookCardRadius(context),
            child: _CellSurface(
              tone: _CellTone.past,
              child: SizedBox(
                height: cellHeight,
                width: MediaQuery.sizeOf(context).width / 2,
                child: Center(
                  child: Text(
                    context.localized.noPrograms,
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final timelineStart = widget.timelineStart;
    final timelineEnd = state.endDate;
    final timelineWidth = metrics.widthOf(timelineEnd.difference(timelineStart));
    final now = DateTime.now();

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        for (final program in channel.programs)
          if (_cell(program, timelineStart, timelineEnd, timelineWidth, metrics) case final cell?)
            PositionedDirectional(
              start: cell.start,
              top: GuideConstants.padding,
              height: cellHeight,
              // Each cell ends where its programme does, less a gap: the
              // next one starts there, and nothing of either runs under the
              // other.
              width: cell.width,
              child: _ProgramCell(
                program: program,
                metrics: metrics,
                cellStart: cell.start,
                cellWidth: cell.width,
                tone: widget.selectedProgram?.id == program.id
                    ? _CellTone.selected
                    : !program.endDate.isAfter(now)
                    ? _CellTone.past
                    : program.startDate.isAfter(now)
                    ? _CellTone.later
                    : _CellTone.airing,
                autofocus:
                    widget.selectedProgram?.id == program.id &&
                    AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                onTap: () => widget.onProgramSelected?.call(program),
                onLongPress: () => widget.onLongPressProgram?.call(program),
                onFocused: () => widget.scrollToPosition(cell.start - metrics.widthPerMinute * 10),
              ),
            ),
      ],
    );
  }

  /// Where [program]'s cell goes in the row, or null when none of it is in
  /// the guide's window.
  ({double start, double width})? _cell(
    ChannelProgram program,
    DateTime timelineStart,
    DateTime timelineEnd,
    double timelineWidth,
    GuideMetrics metrics,
  ) {
    final visibleStart = program.startDate.isBefore(timelineStart) ? timelineStart : program.startDate;
    final visibleEnd = program.endDate.isAfter(timelineEnd) ? timelineEnd : program.endDate;
    if (!visibleEnd.isAfter(visibleStart)) return null;
    final start = metrics.widthOf(visibleStart.difference(timelineStart)).clamp(0.0, timelineWidth);
    final end = metrics.widthOf(visibleEnd.difference(timelineStart)).clamp(0.0, timelineWidth);
    final width = end - start - GuideConstants.cellGap;
    if (width < GuideConstants.padding) return null;
    return (start: start, width: width);
  }
}

/// Where a programme stands, for how its cell is drawn.
enum _CellTone { past, airing, later, selected }

/// A programme's cell surface in the look: a quiet neutral pane (glass: a
/// translucent pane with a hairline), brighter while the programme is on
/// air, and the look's selected fill for the one that is playing. Past ones
/// keep the pane and dim their words, rather than the whole cell behind a
/// layer.
class _CellSurface extends StatelessWidget {
  const _CellSurface({required this.tone, required this.child, this.lit = false});

  final _CellTone tone;
  final Widget child;

  /// Spotlight's focus: the cell lit, as every other control it lands on is,
  /// rather than a ring.
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final colors = Theme.of(context).colorScheme;
    final glass = look.look == ButtonLook.glass;
    final pane = colors.onSurface;
    var fill = switch (tone) {
      _CellTone.selected => look.selectedFill,
      _CellTone.airing => glass
          ? pane.withValues(alpha: 0.16)
          : Color.alphaBlend(pane.withValues(alpha: 0.10), colors.surfaceContainerHigh),
      _CellTone.later => glass ? pane.withValues(alpha: 0.06) : colors.surfaceContainer,
      _CellTone.past => glass ? pane.withValues(alpha: 0.03) : colors.surfaceContainerLow,
    };
    var content = switch (tone) {
      _CellTone.selected => look.selectedContent,
      _CellTone.past => colors.onSurface.withValues(alpha: 0.55),
      _ => colors.onSurface,
    };
    if (lit) {
      fill = look.focusFill;
      content = look.focusContent;
    }
    final radius = lookCardRadius(context);
    // On air now: a bar of the accent (white in glass) down its start, so
    // what is on is told from what is next without reading the times.
    final airing = tone == _CellTone.airing && !lit;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: radius,
        border: glass ? Border.all(color: pane.withValues(alpha: tone == _CellTone.past ? 0.06 : 0.12)) : null,
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: content),
        child: IconTheme.merge(
          data: IconThemeData(color: content),
          child: !airing
              ? child
              : ClipRRect(
                  borderRadius: radius,
                  child: Stack(
                    children: [
                      child,
                      PositionedDirectional(
                        start: 0,
                        top: 0,
                        bottom: 0,
                        width: 3,
                        child: ColoredBox(color: colors.primary),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _ProgramCell extends StatefulWidget {
  const _ProgramCell({
    required this.program,
    required this.metrics,
    required this.cellStart,
    required this.cellWidth,
    required this.tone,
    required this.autofocus,
    required this.onTap,
    required this.onLongPress,
    required this.onFocused,
  });

  final ChannelProgram program;
  final GuideMetrics metrics;

  /// Where the cell starts in its row, for its words to keep to the visible
  /// start when the cell begins off screen.
  final double cellStart;
  final double cellWidth;
  final _CellTone tone;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onFocused;

  @override
  State<_ProgramCell> createState() => _ProgramCellState();
}

class _ProgramCellState extends State<_ProgramCell> {
  bool _focused = false;
  ScrollPosition? _position;

  /// How far the words sit in from the cell's start: the part of the cell
  /// scrolled out of view, so the title of what is on now stays readable
  /// once the guide has moved on past its start.
  double _indent = 0;

  /// Whether the cell has come within a screen of the view, and is built in
  /// full from then on. A row holds sixteen hours of cells and shows an hour
  /// or two: the far ones are only a stop for the remote, in their place.
  bool _near = false;
  double _screen = 0;

  /// The cell's stop, the same one before and after it is built in full.
  final FocusNode _node = FocusNode();
  bool _selected = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _screen = MediaQuery.sizeOf(context).width;
    final position = Scrollable.maybeOf(context, axis: Axis.horizontal)?.position;
    if (position != _position) {
      _position?.removeListener(_follow);
      _position = position?..addListener(_follow);
      _follow();
    }
    _near = _near || widget.autofocus || _isNear;
  }

  @override
  void didUpdateWidget(_ProgramCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _near = _near || widget.autofocus;
    if (oldWidget.cellStart != widget.cellStart || oldWidget.cellWidth != widget.cellWidth) _follow();
  }

  @override
  void dispose() {
    _position?.removeListener(_follow);
    _node.dispose();
    super.dispose();
  }

  /// Only a cell whose start is out of view moves its words, and it rebuilds
  /// only when that changes: the rest of the row is left alone as it scrolls.
  /// So is a cell that has gone by: its words stop at [_furthest], where they
  /// used to be moved on, unseen, with every pixel of the scroll.
  void _follow() {
    if (!_near && _isNear && mounted) setState(() => _near = true);
    final offset = _offset;
    final indent = (offset - widget.cellStart).clamp(0.0, _furthest(widget.cellWidth)).roundToDouble();
    if (indent != _indent && mounted) setState(() => _indent = indent);
  }

  double get _offset {
    final position = _position;
    return position == null || !position.hasPixels ? 0.0 : position.pixels;
  }

  /// Within a screen of the view, on either side: filled in before it shows.
  bool get _isNear =>
      widget.cellStart < _offset + _screen * 2 && widget.cellStart + widget.cellWidth > _offset - _screen;

  /// How far in the words of a cell [width] wide may go: while there is room
  /// for them before its end.
  static double _furthest(double width) => math.max(0.0, width - 72);

  void _onFocusChanged(bool focus) {
    _selected = focus;
    final lights = ButtonLookData.of(context).focusMark == FocusMark.light;
    if (lights && focus != _focused) setState(() => _focused = focus);
    if (focus && !_near) {
      // Past a programme of hours the next one is still a bare stop. Built in
      // full, the stop leaves the tree for a moment and drops the selection,
      // so it is taken again within the same frame.
      setState(() => _near = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selected) _node.requestFocus();
      });
    }
    if (focus) widget.onFocused();
  }

  @override
  Widget build(BuildContext context) {
    if (!_near) return Focus(focusNode: _node, onFocusChange: _onFocusChanged, child: const SizedBox.expand());
    final program = widget.program;
    final metrics = widget.metrics;
    final l10n = context.localized;
    final textTheme = Theme.of(context).textTheme;
    final subtitle = program.subLabel(l10n);
    final image = program.images?.primary;
    final lights = ButtonLookData.of(context).focusMark == FocusMark.light;
    return FocusButton(
      focusNode: _node,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      autoFocus: widget.autofocus,
      borderRadius: lookCardRadius(context),
      // Spotlight lights the cell itself (below); the others keep their mark.
      visualizeFocus: !lights,
      onFocusChanged: _onFocusChanged,
      child: _CellSurface(
        tone: widget.tone,
        lit: lights && _focused,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // The words keep to the visible start.
            final indent = _indent.clamp(0.0, _furthest(constraints.maxWidth)).toDouble();
            final width = constraints.maxWidth - indent;
            // Too narrow for a word: the cell alone, so no sliver of a
            // title shows at its edge.
            if (width < 48) return const SizedBox.expand();
            final content = DefaultTextStyle.of(context).style.color;
            final quiet = content?.withValues(alpha: content.a * 0.72);
            final showImage = image != null && !metrics.compact && width >= 220 && indent == 0;
            return Padding(
              padding: EdgeInsetsDirectional.only(start: indent),
              child: Row(
                children: [
                  if (showImage)
                    ClipRRect(
                      borderRadius: BorderRadiusDirectional.horizontal(
                        start: lookCardRadius(context).topLeft,
                      ).resolve(Directionality.of(context)),
                      child: AspectRatio(
                        aspectRatio: 0.7,
                        child: FladderImage(
                          image: image.copyWith(key: 'program-${program.id}-${program.name}'),
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            program.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            // The cell's own colour: the theme's would stay
                            // light on spotlight's lit fill.
                            style: (metrics.compact ? textTheme.titleSmall : textTheme.titleMedium)?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: content,
                            ),
                          ),
                          // The episode, when it says more than the title.
                          if (!metrics.compact && subtitle != program.name)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(color: content),
                            ),
                          // The quieter line, in the cell's own colour.
                          Text(
                            '${l10n.formattedTime(program.startDate)} – ${l10n.formattedTime(program.endDate)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(color: quiet),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
