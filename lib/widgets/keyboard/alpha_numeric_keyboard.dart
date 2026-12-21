import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/keyboard/keyboard_layouts.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// The keyboard's measures at a screen's size: a key is 72 x 46 on a
/// 1280 x 720 screen and grows and shrinks with it, the gaps and the panel's
/// edge stay as they are. On a computer they grow no bigger than that.
class KeyboardMetrics {
  const KeyboardMetrics._(this.scale);

  factory KeyboardMetrics.of(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    // A desk is seen from arm's length: the keys keep their 1280 x 720 size
    // on a bigger window, where a television's grow for the sofa.
    final largest = AdaptiveLayout.televisionOf(context) ? 1.6 : 1.0;
    final scale = (size.width / 1280 < size.height / 720 ? size.width / 1280 : size.height / 720).clamp(0.7, largest);
    return KeyboardMetrics._(scale.toDouble());
  }

  final double scale;

  /// These measures, smaller where [columns] keys would not fit in [width].
  KeyboardMetrics fitting(double width, int columns) {
    if (!width.isFinite || gridWidth(columns) + padding * 2 <= width) return this;
    final keyWidth = (width - padding * 2 - (columns - 1) * gap) / columns;
    return KeyboardMetrics._((keyWidth / 72).clamp(0.3, scale).toDouble());
  }

  double get keyWidth => 72 * scale;
  double get keyHeight => 46 * scale;
  static const double gap = 6;

  /// Round the keys, between them and the panel's edge.
  static const double padding = 12;

  double widthOf(int span) => span * keyWidth + (span - 1) * gap;
  double gridWidth(int columns) => widthOf(columns);
  double get pillHeight => (38 * scale).clamp(32, 56).toDouble();
  double get fontSize => 19 * scale;
  double get wordFontSize => 15 * scale;
  double get iconSize => 22 * scale;
}

/// The colours of the keyboard over the page, from the look and the theme.
///
/// The panel is the surface at half strength, frosted; the keys sit a shade
/// darker than it in the dark theme, so they keep their edge over a bright
/// poster. In a light theme, and in classic, the look's own key fill is
/// already darker than the pane.
class KeyboardColors {
  const KeyboardColors._({required this.panel, required this.keyFill, required this.pillFill});

  factory KeyboardColors.of(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final look = ButtonLookData.of(context);
    final dark = scheme.brightness == Brightness.dark;
    const ink = Color(0xFF0C0A0E);
    final tinted = dark && look.look != ButtonLook.classic;
    return KeyboardColors._(
      panel: scheme.surface.withValues(alpha: 0.5),
      keyFill: tinted ? ink.withValues(alpha: 0.42) : null,
      // The pills float on the page with no pane behind them.
      pillFill: switch ((tinted, dark)) {
        (true, _) => ink.withValues(alpha: 0.62),
        (false, false) when look.look != ButtonLook.classic => Color.alphaBlend(
          look.secondaryFill,
          scheme.surface,
        ).withValues(alpha: 0.9),
        _ => null,
      },
    );
  }

  final Color panel;

  /// Null: the look's own.
  final Color? keyFill;
  final Color? pillFill;
}

/// The frosted, half see-through pane the keys sit on, as wide as they are
/// with the same edge all round. Frosted only where blur is on in the
/// settings; without it the pane is nearly solid, so the keys still read.
class KeyboardPane extends ConsumerWidget {
  const KeyboardPane({required this.child, required this.radius, super.key});

  final Widget child;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blur = ref.watch(clientSettingsProvider.select((value) => value.enableBlurEffects));
    final colors = KeyboardColors.of(context);
    Widget pane = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: blur ? colors.panel : colors.panel.withValues(alpha: 0.88),
      ),
      child: Padding(padding: const EdgeInsets.all(KeyboardMetrics.padding), child: child),
    );
    if (blur) {
      pane = ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16), child: pane),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 50, offset: Offset(0, 18))],
      ),
      child: pane,
    );
  }
}

/// The app's on-screen keys: three rows of characters, the third ending in
/// the main action, and a row of actions, all on one grid (see [keyGridFor]).
///
/// The remote moves over the keys by the grid: up and down to the key under
/// the same column, left and right to the next key, stopping at the edges.
/// Up from the top row is [onUpFromTop]'s.
class AlphaNumericKeyboard extends ConsumerStatefulWidget {
  final void Function(String character) onCharacter;
  final TextInputType keyboardType;
  final TextInputAction keyboardActionType;
  final VoidCallback onBackspace;

  /// Moves the caret by that many characters.
  final void Function(int by)? onCursor;
  final VoidCallback onDone;

  /// Up from the top row of keys. Null keeps the selection on the keys.
  final VoidCallback? onUpFromTop;

  /// Whether the first key takes the selection as the keys are built.
  final bool autofocus;

  const AlphaNumericKeyboard({
    required this.onCharacter,
    this.keyboardType = TextInputType.name,
    this.keyboardActionType = TextInputAction.done,
    required this.onBackspace,
    this.onCursor,
    required this.onDone,
    this.onUpFromTop,
    this.autofocus = true,
    super.key,
  });

  @override
  ConsumerState<AlphaNumericKeyboard> createState() => AlphaNumericKeyboardState();
}

class AlphaNumericKeyboardState extends ConsumerState<AlphaNumericKeyboard> {
  static final _numericKeyboardTypes = {
    TextInputType.number,
    TextInputType.phone,
    const TextInputType.numberWithOptions(decimal: true, signed: false),
    const TextInputType.numberWithOptions(decimal: false, signed: true),
    const TextInputType.numberWithOptions(decimal: true, signed: true),
  };

  /// Numbers start on the symbols.
  late KeyboardLayer layer = _numericKeyboardTypes.contains(widget.keyboardType)
      ? KeyboardLayer.symbols
      : KeyboardLayer.letters;
  bool shift = false;

  /// One node per place on the grid, kept while the layer changes so the
  /// selection stays on the key that changed it.
  final Map<(int, int), FocusNode> _nodes = {};

  /// The column the remote is moving down or up through, so a pass over a
  /// wide key (space) comes back to the column it started in.
  double _column = 0.5;
  (int, int) _last = (0, 0);

  late KeyGrid grid;

  FocusNode _node(int row, int index) =>
      _nodes.putIfAbsent((row, index), () => FocusNode(debugLabel: 'Key $row:$index'));

  /// The key the selection was last on, or the first.
  void focusKeys() {
    final (row, index) = _last;
    if (row < grid.rows.length && index < grid.rows[row].length) {
      _node(row, index).requestFocus();
    } else {
      _node(0, 0).requestFocus();
    }
  }

  bool get hasFocus => _nodes.values.any((node) => node.hasFocus);

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  (int, int)? _focused() {
    for (final entry in _nodes.entries) {
      if (entry.value.hasPrimaryFocus) return entry.key;
    }
    return null;
  }

  void _focus(int row, int index) {
    _last = (row, index);
    _node(row, index).requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final at = _focused();
    if (at == null) return KeyEventResult.ignored;
    final (row, index) = at;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      final next = index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      if (next >= 0 && next < grid.rows[row].length) {
        _column = grid.startOf(row, next) + grid.rows[row][next].span / 2;
        _focus(row, next);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      final next = row + (key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      if (next < 0) {
        _last = at;
        widget.onUpFromTop?.call();
        return KeyEventResult.handled;
      }
      if (next < grid.rows.length) _focus(next, grid.keyAt(next, _column));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _press(KeySpec key) {
    switch (key.kind) {
      case KeyKind.character:
        widget.onCharacter(shift ? key.character!.toUpperCase() : key.character!);
        // Shift is for the one letter, as a phone's is.
        if (shift) setState(() => shift = false);
      case KeyKind.done:
        widget.onDone();
      case KeyKind.shift:
        setState(() => shift = !shift);
      case KeyKind.layer:
        setState(() => layer = layer == KeyboardLayer.letters ? KeyboardLayer.symbols : KeyboardLayer.letters);
      case KeyKind.space:
        widget.onCharacter(' ');
      case KeyKind.cursorLeft:
        widget.onCursor?.call(-1);
      case KeyKind.cursorRight:
        widget.onCursor?.call(1);
      case KeyKind.backspace:
        widget.onBackspace();
    }
  }

  IconData get _doneIcon => switch (widget.keyboardActionType) {
    TextInputAction.search => IconsaxPlusLinear.search_normal_1,
    TextInputAction.next => IconsaxPlusLinear.arrow_right_3,
    TextInputAction.send => IconsaxPlusBold.send_1,
    TextInputAction.go => IconsaxPlusLinear.arrow_right_3,
    _ => Icons.check_rounded,
  };

  String _doneLabel(BuildContext context) => switch (widget.keyboardActionType) {
    TextInputAction.search => context.localized.search,
    _ => context.localized.done,
  };

  Widget _key(BuildContext context, KeyboardMetrics metrics, int row, int index, KeySpec key) {
    final look = ButtonLookData.of(context);
    final colors = KeyboardColors.of(context);
    final radius = look.radiusFor(LookRole.secondary);
    final width = metrics.widthOf(key.span);
    final word = TextStyle(fontSize: metrics.wordFontSize, fontWeight: FontWeight.w500);
    final (Widget label, String semantics) = switch (key.kind) {
      KeyKind.character => (
        Text(
          shift ? key.character!.toUpperCase() : key.character!,
          style: TextStyle(fontSize: metrics.fontSize, fontWeight: FontWeight.w500),
          maxLines: 1,
        ),
        key.character!,
      ),
      KeyKind.done => (Icon(_doneIcon, size: metrics.iconSize), _doneLabel(context)),
      KeyKind.shift => (Icon(Icons.keyboard_capslock_rounded, size: metrics.iconSize), context.localized.keyboardShift),
      KeyKind.layer => (
        Text(layer == KeyboardLayer.letters ? '123' : 'abc', style: word, maxLines: 1),
        layer == KeyboardLayer.letters ? '123' : 'abc',
      ),
      KeyKind.space => (
        Text(context.localized.keyboardSpace, style: word, maxLines: 1),
        context.localized.keyboardSpace,
      ),
      KeyKind.cursorLeft => (
        Icon(Icons.chevron_left_rounded, size: metrics.iconSize * 1.2),
        context.localized.keyboardCursorLeft,
      ),
      KeyKind.cursorRight => (
        Icon(Icons.chevron_right_rounded, size: metrics.iconSize * 1.2),
        context.localized.keyboardCursorRight,
      ),
      KeyKind.backspace => (Icon(Icons.backspace_rounded, size: metrics.iconSize), context.localized.delete),
    };
    final node = _node(row, index);
    return Semantics(
      label: semantics,
      excludeSemantics: key.kind != KeyKind.character,
      child: LookButton(
        // Search is the main action; shift held is the look's chosen key;
        // the rest are keys, a shade darker than the pane.
        role: switch (key.kind) {
          KeyKind.done => LookRole.primary,
          KeyKind.shift => LookRole.tile,
          _ => LookRole.secondary,
        },
        selected: key.kind == KeyKind.shift && shift,
        fill: key.kind == KeyKind.done ? null : colors.keyFill,
        radius: radius,
        focusNode: node,
        autofocus: widget.autofocus && row == 0 && index == 0,
        onFocusChanged: (value) {
          if (!value) return;
          _last = (row, index);
          final start = grid.startOf(row, index);
          final end = start + key.span;
          // Keep the column the remote came down through while it still
          // falls on this key; otherwise this key's middle.
          if (_column < start || _column >= end) _column = start + key.span / 2;
        },
        width: width,
        height: metrics.keyHeight,
        padding: EdgeInsets.zero,
        onTap: () => _press(key),
        child: label is Text ? FittedBox(fit: BoxFit.scaleDown, child: label) : label,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final language = ref.watch(
      clientSettingsProvider.select(
        (value) => value.selectedLocale ?? WidgetsBinding.instance.platformDispatcher.locale,
      ),
    );
    final style = ref.watch(clientSettingsProvider.select((value) => value.keyboardLayout));
    grid = keyGridFor(languageCode: language.languageCode, style: style, layer: layer);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _keys(context, KeyboardMetrics.of(context).fitting(constraints.maxWidth, grid.columns)),
    );
  }

  Widget _keys(BuildContext context, KeyboardMetrics metrics) {
    final look = ButtonLookData.of(context);
    final keyRadius = look.radiusFor(LookRole.secondary).topLeft.x;
    // Round the keys at the keys' distance: a pill's half height, or the
    // classic key's corner, plus the edge.
    final paneRadius = BorderRadius.circular(
      (keyRadius >= 999 ? metrics.keyHeight / 2 : keyRadius) + KeyboardMetrics.padding,
    );
    final gridWidth = metrics.gridWidth(grid.columns);
    return KeyboardPane(
      radius: paneRadius,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: SizedBox(
          width: gridWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KeyboardMetrics.gap,
            children: [
              for (var r = 0; r < grid.rows.length; r++)
                Padding(
                  padding: EdgeInsets.only(left: grid.offsetOf(r) * (metrics.keyWidth + KeyboardMetrics.gap)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: KeyboardMetrics.gap,
                    children: [
                      for (var i = 0; i < grid.rows[r].length; i++) _key(context, metrics, r, i, grid.rows[r][i]),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
