import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/digit_keys.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

class PassCodeInput extends ConsumerStatefulWidget {
  final ValueChanged<String> passCode;
  const PassCodeInput({required this.passCode, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PassCodeInputState();
}

class _PassCodeInputState extends ConsumerState<PassCodeInput> {
  final passCodeLength = 4;
  var currentPasscode = "";

  /// The code is complete and the dialog on its way out. The keyboard handler
  /// lives until the dialog is gone, after its exit animation: a fifth digit
  /// typed quickly made a second code and popped a second time, closing the
  /// page under the dialog.
  bool _done = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent value) {
    if (_done) return false;
    if (value is KeyDownEvent) {
      final digit = digitOfKey(value.logicalKey);
      if (digit != null) {
        addToPassCode('$digit');
        return true;
      }
      if (value.logicalKey == LogicalKeyboardKey.backspace) {
        backSpace();
        return true;
      }
    }
    return false;
  }

  /// The pad's measure: a key, the gap between keys, and the width of a row
  /// of three - the code's cells above take the same width, so the two line
  /// up rather than the cells running past the keys.
  static const double _keySize = 64;
  static const double _gap = 16;
  static const double _padWidth = _keySize * 3 + _gap * 2;
  static const double _cellGap = 10;

  @override
  Widget build(BuildContext context) {
    final look = ButtonLookData.of(context);
    final colors = Theme.of(context).colorScheme;
    // Rounded enough to echo the round keys under them.
    final cellRadius = BorderRadius.circular(math.max(look.rowRadius, 16));
    Widget keys(List<Widget> row) => Row(mainAxisSize: MainAxisSize.min, spacing: _gap, children: row);
    return LookAlertDialog(
      scrollable: true,
      content: Center(
        child: SizedBox(
          width: _padWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: _gap,
            children: [
              // The code so far: the look's field, a dot for each digit, the
              // next one to fill marked the way a focused field is.
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  spacing: _cellGap,
                  children: List.generate(passCodeLength, (index) {
                    final filled = currentPasscode.length > index;
                    final next = currentPasscode.length == index;
                    return Expanded(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        height: 56,
                        decoration: BoxDecoration(
                          color: look.secondaryFill,
                          borderRadius: cellRadius,
                          border: next
                              ? Border.all(color: look.look == ButtonLook.glass ? look.ringColor : colors.primary, width: 2)
                              : (look.secondaryBorder == null ? null : Border.all(color: look.secondaryBorder!)),
                        ),
                        alignment: Alignment.center,
                        child: AnimatedScale(
                          duration: const Duration(milliseconds: 120),
                          scale: filled ? 1 : 0,
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(color: colors.onSurface, shape: BoxShape.circle),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
              keys([1, 2, 3].map(passCodeNumber).toList()),
              keys([4, 5, 6].map(passCodeNumber).toList()),
              keys([7, 8, 9].map(passCodeNumber).toList()),
              keys([backSpaceButton, passCodeNumber(0), clearAllButton]),
            ],
          ),
        ),
      ),
    );
  }

  /// One key of the pad: the look's button, round. Every key is the one
  /// style; clearing says what it does with its red mark, not a second fill.
  Widget _key({
    required Widget child,
    required VoidCallback onTap,
    Color? content,
    bool autofocus = false,
  }) {
    const size = _keySize;
    // Classic's tonal secondary tinted all twelve keys in the accent, with
    // accent figures: heavy for a pad. A neutral key with plain figures,
    // the accent left for the remote's mark and the cell to fill next - as
    // the other looks' keys already are.
    final classic = ButtonLookData.of(context).look == ButtonLook.classic;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return LookButton(
      role: LookRole.secondary,
      autofocus: autofocus,
      fill: classic ? onSurface.withValues(alpha: 0.08) : null,
      content: content,
      width: size,
      height: size,
      padding: EdgeInsets.zero,
      radius: BorderRadius.circular(size),
      onTap: onTap,
      // The figure's colour, not the key's: only the clear key has a colour
      // of its own (its red), and classic marks focus with a ring, so the
      // figures keep theirs when the remote lands.
      child: classic && content == null
          ? DefaultTextStyle.merge(
              style: TextStyle(color: onSurface),
              child: IconTheme.merge(data: IconThemeData(color: onSurface), child: child),
            )
          : child,
    );
  }

  Widget passCodeNumber(int value) {
    return _key(
      autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad ? value == 1 : false,
      onTap: () {
        addToPassCode(value.toString());
      },
      child: Text(
        value.toString(),
        // Size and weight only: the colour is the key's own, from the look.
        style: TextStyle(fontSize: Theme.of(context).textTheme.displaySmall?.fontSize, fontWeight: FontWeight.bold),
      ),
    );
  }

  void addToPassCode(String value) async {
    if (_done) return;
    String newPasscode = currentPasscode + value.toString();
    if (newPasscode.length == passCodeLength) {
      _done = true;
      Navigator.of(context).pop();
      await Future.delayed(const Duration(milliseconds: 250));
      widget.passCode(newPasscode);
    } else {
      setState(() {
        currentPasscode = newPasscode;
      });
    }
  }

  void backSpace() {
    if (_done) return;
    setState(() {
      if (currentPasscode.isNotEmpty) {
        currentPasscode = currentPasscode.substring(0, currentPasscode.length - 1);
      }
    });
  }

  Widget get clearAllButton {
    return _key(
      content: Theme.of(context).colorScheme.error,
      onTap: () {
        setState(() {
          currentPasscode = "";
        });
      },
      child: const Icon(
        Icons.clear_rounded,
        size: 30,
      ),
    );
  }

  Widget get backSpaceButton {
    return _key(
      onTap: () => backSpace(),
      child: const Icon(
        Icons.backspace_rounded,
        size: 26,
      ),
    );
  }
}

void showPassCodeDialog(BuildContext context, ValueChanged<String> newPin) {
  showTvDialog(
    context: context,
    builder: (context) => PassCodeInput(
      passCode: (value) {
        newPin.call(value);
      },
    ),
  );
}
