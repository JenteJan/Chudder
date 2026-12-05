import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/keyboard/keyboard_localization.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class AlphaNumericKeyboard extends ConsumerStatefulWidget {
  final void Function(String character) onCharacter;
  final TextInputType keyboardType;
  final TextInputAction keyboardActionType;
  final VoidCallback onBackspace;

  /// Moves the caret by that many characters; without it there are no
  /// arrow keys.
  final void Function(int by)? onCursor;
  final VoidCallback onClear;
  final VoidCallback onDone;

  const AlphaNumericKeyboard({
    required this.onCharacter,
    this.keyboardType = TextInputType.name,
    this.keyboardActionType = TextInputAction.done,
    required this.onBackspace,
    this.onCursor,
    required this.onClear,
    required this.onDone,
    super.key,
  });

  @override
  ConsumerState<AlphaNumericKeyboard> createState() => _AlphaNumericKeyboardState();
}

class _AlphaNumericKeyboardState extends ConsumerState<AlphaNumericKeyboard> {
  static final _numericKeyboardTypes = {
    TextInputType.number,
    TextInputType.phone,
    const TextInputType.numberWithOptions(decimal: true, signed: false),
    const TextInputType.numberWithOptions(decimal: false, signed: true),
    const TextInputType.numberWithOptions(decimal: true, signed: true),
  };

  bool usingAlpha = true;
  bool shift = false;
  late TextInputType type = widget.keyboardType;
  late TextInputAction actionType = widget.keyboardActionType;

  bool get isNumericKeyboard => _numericKeyboardTypes.contains(type);

  List<List<String>> activeLayout(Locale locale) {
    if (isNumericKeyboard) {
      return [
        ['1', '2', '3', '⌫'],
        ['4', '5', '6', ','],
        ['7', '8', '9', '.'],
        ['', '0', ''],
      ];
    }

    final localeLayouts = KeyboardLayouts.layouts.containsKey(locale.languageCode)
        ? KeyboardLayouts.layouts[locale.languageCode]!
        : KeyboardLayouts.layouts['en']!;
    return usingAlpha ? localeLayouts[KeyboardLayer.alpha]! : localeLayouts[KeyboardLayer.numericExtra]!;
  }

  /// A label in the button's own colour. The text theme's styles carry a
  /// colour of their own, and a label wearing it stayed pale on the key the
  /// selection had turned inside out - white on white.
  TextStyle get _keyLabelStyle =>
      TextStyle(fontSize: Theme.of(context).textTheme.titleLarge?.fontSize, fontWeight: FontWeight.bold);

  Widget buildKey(String label, {required double height, bool autofocus = false}) {
    return Padding(
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        height: height,
        child: label.isEmpty
            ? null
            // The look's button: its fill, its focus mark, its colour for the
            // label, so a lit spotlight key is dark on light like any other.
            : LookButton(
                role: LookRole.secondary,
                autofocus: autofocus,
                height: height,
                padding: const EdgeInsets.all(6),
                onTap: () {
                  switch (label) {
                    case '⌫':
                      widget.onBackspace();
                      break;
                    case '123':
                    case 'ABC':
                      setState(() => usingAlpha = !usingAlpha);
                      break;
                    default:
                      widget.onCharacter(shift ? label.toUpperCase() : label.toLowerCase());
                  }
                },
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: switch (label) {
                    '⌫' => const Icon(Icons.backspace_rounded, size: 28),
                    _ => Text(
                      shift ? label.toUpperCase() : label.toLowerCase(),
                      style: _keyLabelStyle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                    ),
                  },
                ),
              ),
      ),
    );
  }

  Widget buildAction(KeyboardActions action, double height) {
    return Padding(
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        height: height,
        // Shift held down is the look's selected key; done is its main one.
        child: LookButton(
          role: switch (action) {
            KeyboardActions.action => LookRole.primary,
            KeyboardActions.shift => LookRole.tile,
            _ => LookRole.secondary,
          },
          selected: action == KeyboardActions.shift && shift,
          height: height,
          padding: const EdgeInsets.all(6),
          tooltip: switch (action) {
            KeyboardActions.space || KeyboardActions.clear => null,
            _ => action.label(context),
          },
          onTap: () {
            switch (action) {
              case KeyboardActions.space:
                widget.onCharacter(" ");
                break;
              case KeyboardActions.clear:
                widget.onClear();
                break;
              case KeyboardActions.action:
                widget.onDone();
                break;
              case KeyboardActions.cursorLeft:
                widget.onCursor?.call(-1);
                break;
              case KeyboardActions.cursorRight:
                widget.onCursor?.call(1);
                break;
              case KeyboardActions.shift:
                setState(() {
                  shift = !shift;
                });
                break;
            }
          },
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: switch (action) {
              KeyboardActions.action => Icon(switch (actionType) {
                TextInputAction.next => IconsaxPlusBold.next,
                TextInputAction.done => Icons.check_rounded,
                TextInputAction.send => IconsaxPlusBold.send_1,
                _ => IconsaxPlusBold.send_1,
              }, size: 28),
              KeyboardActions.shift => const Icon(Icons.keyboard_capslock_rounded, size: 28),
              KeyboardActions.cursorLeft => const Icon(Icons.chevron_left_rounded, size: 32),
              KeyboardActions.cursorRight => const Icon(Icons.chevron_right_rounded, size: 32),
              // In the app's sentence case, as every other label: "SPACE"
              // and "CLEAR" were the only words on screen in capitals.
              _ => Text(action.label(context), style: _keyLabelStyle, maxLines: 1),
            },
          ),
        ),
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
    final rows = activeLayout(language);
    final columns = rows.fold<int>(0, (most, row) => row.length > most ? row.length : most);

    final helperButtons = switch (type) {
      TextInputType.url => ["https://", "http://", ".", "://", ".com", ".nl"],
      TextInputType.emailAddress => ["@gmail.com", "@hotmail.com"],
      _ => <String>[],
    };

    final actions = KeyboardActions.values
        .where(
          (action) =>
              widget.onCursor != null ||
              (action != KeyboardActions.cursorLeft && action != KeyboardActions.cursorRight),
        )
        .toList();

    // The keys fill the keyboard's width; their height is what the screen
    // has room for, between a small key and a comfortable one.
    return LayoutBuilder(
      builder: (context, constraints) {
        const helperHeight = 44.0;
        final reserved = (helperButtons.isNotEmpty ? helperHeight + 6 + 16 : 0) + 12 * 2;
        final available = constraints.maxHeight.isFinite ? constraints.maxHeight - reserved : double.infinity;
        // The keys' rows and the actions' row share what is left.
        // 28 at the least: a television is 540 tall, and at 34 the rows did not fit.
        final keyHeight = ((available / (rows.length + 1)) - 6).clamp(28.0, 60.0);

        return FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int r = 0; r < rows.length; r++)
                    Row(
                      children: [
                        for (int c = 0; c < columns; c++)
                          Expanded(
                            child: buildKey(
                              c < rows[r].length ? rows[r][c] : '',
                              height: keyHeight,
                              autofocus: r == 0 && c == 0,
                            ),
                          ),
                      ],
                    ),
                ],
              ),
              if (helperButtons.isNotEmpty) ...[
                Row(
                  children: helperButtons
                      .map(
                        (e) => Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: SizedBox(
                              height: helperHeight,
                              child: LookButton(
                                role: LookRole.secondary,
                                height: helperHeight,
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                onTap: () => widget.onCharacter(e),
                                child: FittedBox(fit: BoxFit.scaleDown, child: Text(e, maxLines: 1)),
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const Divider(height: 4),
              ],
              Row(
                children: [
                  for (final action in actions)
                    Expanded(
                      flex: action == KeyboardActions.space ? 3 : (action == KeyboardActions.clear ? 2 : 1),
                      child: buildAction(action, keyHeight),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

enum KeyboardActions {
  shift,
  cursorLeft,
  space,
  cursorRight,
  clear,
  action;

  const KeyboardActions();

  String label(BuildContext context) {
    return switch (this) {
      KeyboardActions.space => context.localized.keyboardSpace,
      KeyboardActions.clear => context.localized.clear,
      KeyboardActions.action => context.localized.done,
      KeyboardActions.shift => context.localized.keyboardShift,
      KeyboardActions.cursorLeft => context.localized.keyboardCursorLeft,
      KeyboardActions.cursorRight => context.localized.keyboardCursorRight,
    };
  }
}
