import 'dart:async';
import 'dart:developer';

import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
/// A [LookButton] whose [onTap] may return a future: while it runs the button
/// shows a spinner in front of its content and takes no second press. The
/// one waiting button of the app - [FilledButtonAwait] and the dialogs'
/// [LookDialogAction] are this with a role.
class LookAwaitButton extends StatefulWidget {
  const LookAwaitButton({
    required this.role,
    required this.onTap,
    required this.child,
    this.icon,
    this.height = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.autofocus = false,
    this.focusNode,
    super.key,
  });

  final LookRole role;

  /// Null shows the button dimmed, with nothing to do.
  final FutureOr<dynamic> Function()? onTap;
  final Widget child;
  final Widget? icon;
  final double? height;
  final EdgeInsetsGeometry padding;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  State<LookAwaitButton> createState() => _LookAwaitButtonState();
}

class _LookAwaitButtonState extends State<LookAwaitButton> {
  bool _busy = false;

  Future<void> _press() async {
    // The call itself inside the try: an action that throws before it
    // returns a future went past the catch and out of the button.
    try {
      final result = widget.onTap?.call();
      if (result is! Future) return;
      setState(() => _busy = true);
      await result;
    } catch (e) {
      log(e.toString());
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LookButton(
      role: widget.role,
      height: widget.height,
      padding: widget.padding,
      autofocus: widget.autofocus,
      focusNode: widget.focusNode,
      // Still pressable while it waits, only doing nothing: a button with
      // nothing to do gives up the remote's selection, which then fell on
      // the dialog's cancel - one more press and the wait was cancelled.
      onTap: widget.onTap == null ? null : (_busy ? () {} : _press),
      icon: _busy
          ? Builder(
              builder: (context) => SizedBox.square(
                dimension: 16,
                child: LookSpinner(color: IconTheme.of(context).color),
              ),
            )
          : widget.icon,
      child: widget.child,
    );
  }
}

/// The main action that waits on what it starts (save, sign in): the look's
/// primary button, or its secondary one for [FilledButtonAwait.tonal].
class FilledButtonAwait extends StatelessWidget {
  final FutureOr<dynamic> Function()? onPressed;
  final Widget child;

  final bool _tonal;

  const FilledButtonAwait({
    required this.onPressed,
    required this.child,
    super.key,
  }) : _tonal = false;

  const FilledButtonAwait.tonal({
    required this.onPressed,
    required this.child,
    super.key,
  }) : _tonal = true;

  @override
  Widget build(BuildContext context) {
    return LookAwaitButton(
      role: _tonal ? LookRole.secondary : LookRole.primary,
      onTap: onPressed,
      child: child,
    );
  }
}
