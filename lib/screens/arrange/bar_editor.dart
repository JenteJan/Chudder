import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/settings/arrangement.dart';
import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/screens/arrange/arranged.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';

/// A phone's bar in a sheet, to arrange where it is: held in the bar, or
/// asked for by something that wants a place in it ([put]) while it is full.
///
/// [more] is what else the entry that was held offers.
Future<void> showBarEditor(BuildContext context, {String? put, List<ItemAction> more = const []}) =>
    showBottomSheetPill(
      context: context,
      title: context.localized.arrangeBar,
      content: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (more.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final action in more.whereType<ItemActionButton>())
                    LookChip(
                      icon: action.icon,
                      label: action.label ?? const SizedBox.shrink(),
                      selected: action.selected,
                      onTap: () {
                        Navigator.of(context).pop();
                        action.action?.call();
                      },
                    ),
                ],
              ),
            BarEditor(put: put, ways: true),
          ],
        ),
      ),
    );

/// A phone's bar as it is, to change by hand: dragged into order, a tap takes
/// an entry out, and a tap on one of those under it puts it in - in the place
/// of one that is tapped next, when the bar is full.
class BarEditor extends ConsumerStatefulWidget {
  const BarEditor({this.put, this.ways = false, super.key});

  /// What is to get a place in a full bar.
  final String? put;

  /// Whether the ways back are here; a page around it may have its own.
  final bool ways;

  @override
  ConsumerState<BarEditor> createState() => _BarEditorState();
}

class _BarEditorState extends ConsumerState<BarEditor> {
  late String? _putting = widget.put;
  late final Arrangement _arrangement = ref.read(arrangementProvider);
  late final VoidCallback _undo = _arrangement.keepBar(BarKind.phone);
  late final List<Placed> _before = ref.read(barArrangementProvider(BarKind.phone));

  @override
  void initState() {
    super.initState();
    // Taken now, before anything is changed.
    _undo;
    _before;
  }

  void _tapPlace(String key) {
    final putting = _putting;
    if (putting == null) {
      _arrangement.showInBar(BarKind.phone, key, false);
    } else {
      _arrangement.swapInBar(putting, key);
      setState(() => _putting = null);
    }
  }

  void _tapOther(String key) {
    if (_putting == key) {
      setState(() => _putting = null);
    } else {
      final fits = _arrangement.showInBar(BarKind.phone, key, true);
      setState(() => _putting = fits ? null : key);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.localized;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final places = ref.watch(barArrangementProvider(BarKind.phone));
    final looks = <String, PlacedLook>{
      for (final place in places) place.key: ?placedLook(context, ref.watch, place.key, home: false),
    };
    final shown = [
      for (final place in places)
        if (place.shown && looks.containsKey(place.key)) place.key,
    ];
    final others = [
      for (final labels in const [true, false])
        for (final place in places)
          if (!place.shown && looks.containsKey(place.key) && place.key.startsWith(BarKeys.label) == labels) place.key,
    ];
    // Given a place meanwhile, or gone.
    final putting = others.contains(_putting) ? _putting : null;
    final loose = shown.where((key) => key != HomeTabs.dashboard.name).toList();

    Widget place(String key) {
      final leaves = canLeaveBar(key);
      return _BarPlace(
        look: looks[key]!,
        // To choose from, they are ringed instead.
        mark: leaves && putting == null ? IconsaxPlusBold.minus_cirlce : null,
        wanted: putting != null && leaves,
        dimmed: putting != null && !leaves,
        hint: !leaves
            ? null
            : putting == null
            ? l10n.arrangeOutOfBar
            : l10n.arrangeBarReplace(looks[putting]!.name),
        onTap: leaves ? () => _tapPlace(key) : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth / kPhoneBarEntries;
              return SizedBox(
                height: 58 + MediaQuery.textScalerOf(context).scale(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: width, child: place(HomeTabs.dashboard.name)),
                    SizedBox(
                      width: width * loose.length,
                      child: ReorderableList(
                        scrollDirection: Axis.horizontal,
                        physics: const NeverScrollableScrollPhysics(),
                        itemExtent: width,
                        itemCount: loose.length,
                        onReorderItem: (from, to) =>
                            _arrangement.setBar(BarKind.phone, places.inOrder(loose.moved(from, to))),
                        proxyDecorator: (child, _, _) => Material(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(16),
                          elevation: 6,
                          child: child,
                        ),
                        itemBuilder: (context, at) => ReorderableDragStartListener(
                          key: ValueKey(loose[at]),
                          index: at,
                          child: SizedBox(width: width, child: place(loose[at])),
                        ),
                      ),
                    ),
                    for (var i = shown.length; i < kPhoneBarEntries; i++)
                      SizedBox(
                        width: width,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Container(
                            margin: const EdgeInsets.only(top: 6),
                            width: _BarPlace.ground,
                            height: _BarPlace.ground,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: colors.outlineVariant),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              putting == null ? l10n.arrangeBarHint : l10n.arrangeBarReplace(looks[putting]!.name),
              style: putting == null
                  ? theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)
                  : theme.textTheme.titleSmall?.copyWith(color: colors.primary),
            ),
          ),
        ),
        if (others.isNotEmpty) ...[
          LookSectionLabel(l10n.arrangeBarAdd),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final key in others)
                LookChip(
                  key: ValueKey(key),
                  icon: Icon(looks[key]!.icon),
                  label: Text(looks[key]!.name),
                  selected: key == putting,
                  onTap: () => _tapOther(key),
                ),
            ],
          ),
        ],
        if (widget.ways)
          Padding(
            padding: const EdgeInsets.only(top: 20),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                LookButton(
                  role: LookRole.secondary,
                  icon: const Icon(IconsaxPlusLinear.undo),
                  onTap: _same(places, _before)
                      ? null
                      : () {
                          _undo();
                          setState(() => _putting = null);
                        },
                  child: Text(l10n.labelUndo),
                ),
                LookButton(
                  role: LookRole.secondary,
                  icon: const Icon(IconsaxPlusLinear.refresh),
                  onTap: () {
                    _arrangement.resetBar(BarKind.phone);
                    setState(() => _putting = null);
                  },
                  child: Text(l10n.arrangeReset),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static bool _same(List<Placed> a, List<Placed> b) {
    List<String> shown(List<Placed> places) => [
      for (final place in places)
        if (place.shown) place.key,
    ];
    return shown(a).join('\n') == shown(b).join('\n');
  }
}

/// One entry of the bar as it is arranged: its icon, what a tap does to it,
/// and its name.
class _BarPlace extends StatelessWidget {
  const _BarPlace({
    required this.look,
    required this.mark,
    required this.wanted,
    required this.dimmed,
    required this.hint,
    required this.onTap,
  });

  static const double ground = 40;

  final PlacedLook look;
  final IconData? mark;

  /// Whether it is one of those to choose from.
  final bool wanted;
  final bool dimmed;
  final String? hint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      button: onTap != null,
      label: look.name,
      hint: hint,
      excludeSemantics: true,
      onTap: onTap,
      child: Opacity(
        opacity: dimmed ? 0.4 : 1,
        child: FocusButton(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              spacing: 4,
              children: [
                SizedBox(
                  width: ground + 8,
                  height: ground,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: ground,
                        height: ground,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.surfaceContainerHighest,
                          border: wanted ? Border.all(color: colors.primary, width: 2) : null,
                        ),
                        child: Icon(look.icon, size: 22, color: colors.onSurface),
                      ),
                      if (mark case final mark?)
                        PositionedDirectional(
                          top: -4,
                          end: -2,
                          child: DecoratedBox(
                            decoration: BoxDecoration(shape: BoxShape.circle, color: colors.surface),
                            child: Icon(mark, size: 18, color: colors.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    look.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(fontSize: 10, letterSpacing: 0),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
