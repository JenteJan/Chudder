import 'dart:async';

import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/filled_button_await.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// What a dialog's button does, which decides how it is drawn: cancel is the
/// look's plain button, the main action its primary one, a way on that is
/// neither (browse the library, block a language) its secondary one, and an
/// action that cannot be undone (delete, log out, restart) its danger one.
enum LookDialogActionKind { cancel, confirm, secondary, danger }

/// A button at the foot of a dialog, the same size in every dialog of the
/// app: 40 tall, 20 a side, the look's plain / primary / secondary / danger
/// button by [kind]. When [onTap] returns a future the button shows a spinner and
/// takes no second press until it is done, so a dialog that waits on the
/// server (delete, save) needs nothing of its own.
class LookDialogAction extends StatelessWidget {
  const LookDialogAction({
    required this.label,
    required this.onTap,
    this.kind = LookDialogActionKind.confirm,
    this.icon,
    this.autofocus = false,
    this.focusNode,
    super.key,
  });

  const LookDialogAction.cancel({
    required this.label,
    required this.onTap,
    this.icon,
    this.autofocus = false,
    this.focusNode,
    super.key,
  }) : kind = LookDialogActionKind.cancel;

  const LookDialogAction.danger({
    required this.label,
    required this.onTap,
    this.icon,
    this.autofocus = false,
    this.focusNode,
    super.key,
  }) : kind = LookDialogActionKind.danger;

  const LookDialogAction.secondary({
    required this.label,
    required this.onTap,
    this.icon,
    this.autofocus = false,
    this.focusNode,
    super.key,
  }) : kind = LookDialogActionKind.secondary;

  /// The dialog's own size for its buttons.
  static const double height = 40;
  static const EdgeInsets padding = EdgeInsets.symmetric(horizontal: 20);

  final String label;

  /// Null shows the button dimmed, with nothing to do.
  final FutureOr<void> Function()? onTap;
  final LookDialogActionKind kind;
  final Widget? icon;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return LookAwaitButton(
      role: switch (kind) {
        LookDialogActionKind.cancel => LookRole.plain,
        LookDialogActionKind.confirm => LookRole.primary,
        LookDialogActionKind.secondary => LookRole.secondary,
        LookDialogActionKind.danger => LookRole.danger,
      },
      height: height,
      padding: padding,
      autofocus: autofocus,
      focusNode: focusNode,
      icon: icon,
      onTap: onTap,
      child: Text(label),
    );
  }
}

/// The close (x) in a dialog's title line: the app's one [LookCloseButton].
class LookDialogCloseButton extends StatelessWidget {
  const LookDialogCloseButton({this.onTap, this.icon, super.key});

  final VoidCallback? onTap;
  final Widget? icon;

  @override
  Widget build(BuildContext context) => LookCloseButton(onTap: onTap, icon: icon);
}

/// Whether the remote should land on the dialog's cancel button when it opens:
/// on a television nothing else would take the selection, and cancel is the
/// harmless one to start on.
bool _focusCancel(BuildContext context) => AdaptiveLayout.maybeOf(context)?.data.inputDevice == InputDevice.dPad;

/// The app's one "are you sure?" dialog: [title], an optional [message] (or
/// [content] for more than a line of text), a cancel button and a confirm
/// button - the look's danger button when [danger], its main one otherwise.
///
/// Answers true when confirmed. With [onConfirm] the confirm button runs it
/// first, showing a spinner while it waits, and the dialog closes after; the
/// dialog stays open when it throws.
Future<bool> showLookConfirm(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  required String confirmLabel,
  String? cancelLabel,
  bool danger = false,
  Widget? icon,
  FutureOr<void> Function(BuildContext dialogContext)? onConfirm,
  bool barrierDismissible = true,
  bool scrollable = false,
}) async {
  final answer = await showTvDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    builder: (dialogContext) => _LookConfirmDialog(
      icon: icon,
      title: title,
      scrollable: scrollable,
      content: content ?? (message != null ? Text(message) : null),
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      danger: danger,
      onConfirm: onConfirm,
    ),
  );
  return answer ?? false;
}

/// [showLookConfirm]'s dialog. While [onConfirm] runs nothing closes it - not
/// Back, not the barrier, not cancel: closed then, the caller heard "no" while
/// the action went on, and the confirm's own close afterwards took the page
/// under the dialog with it.
class _LookConfirmDialog extends StatefulWidget {
  const _LookConfirmDialog({
    required this.icon,
    required this.title,
    required this.scrollable,
    required this.content,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.danger,
    required this.onConfirm,
  });

  final Widget? icon;
  final String title;
  final bool scrollable;
  final Widget? content;
  final String? cancelLabel;
  final String confirmLabel;
  final bool danger;
  final FutureOr<void> Function(BuildContext dialogContext)? onConfirm;

  @override
  State<_LookConfirmDialog> createState() => _LookConfirmDialogState();
}

class _LookConfirmDialogState extends State<_LookConfirmDialog> {
  bool _busy = false;

  void _close(bool answer) {
    if (!mounted) return;
    // Only while the dialog is still the top route: popping anything else
    // closes a page that was never this dialog's.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(context).pop(answer);
  }

  Future<void> _confirm() async {
    final action = widget.onConfirm;
    if (action == null) return _close(true);
    setState(() => _busy = true);
    try {
      await action(context);
    } catch (_) {
      // The dialog stays open for another try; the button logs it.
      if (mounted) setState(() => _busy = false);
      rethrow;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _close(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: LookAlertDialog(
        icon: widget.icon,
        title: Text(widget.title),
        scrollable: widget.scrollable,
        content: widget.content,
        actions: [
          // While the confirm runs, cancel can do nothing - so it says so,
          // dimmed, rather than looking ready to stop what has started.
          LookDialogAction.cancel(
            label: widget.cancelLabel ?? context.localized.cancel,
            autofocus: _focusCancel(context),
            onTap: _busy ? null : () => _close(false),
          ),
          LookDialogAction(
            kind: widget.danger ? LookDialogActionKind.danger : LookDialogActionKind.confirm,
            label: widget.confirmLabel,
            onTap: _confirm,
          ),
        ],
      ),
    );
  }
}

/// A confirm dialog whose buttons run [accept] / [decline] with the dialog's
/// context, each closing it themselves. Built on the same pieces as
/// [showLookConfirm].
Future<void> showDefaultAlertDialog(
  BuildContext context,
  String title,
  String? content,
  FutureOr Function(BuildContext context)? accept,
  String? acceptTitle,
  FutureOr Function(BuildContext context)? decline,
  String declineTitle, {
  /// Whether accepting cannot be undone (log out, delete, restart): then it
  /// is the look's danger button. A plain question (switch channel, scan)
  /// gets the main action instead.
  bool danger = true,
}) {
  return showTvDialog(
    context: context,
    builder: (context) => LookAlertDialog(
      title: Text(title),
      content: content != null ? Text(content) : null,
      actions: [
        if (decline != null)
          LookDialogAction.cancel(
            label: declineTitle,
            autofocus: _focusCancel(context),
            onTap: () => decline.call(context),
          ),
        if (accept != null)
          LookDialogAction(
            kind: danger ? LookDialogActionKind.danger : LookDialogActionKind.confirm,
            label: acceptTitle ?? context.localized.accept,
            onTap: () => accept.call(context),
          ),
      ],
    ),
  );
}

/// [showDefaultAlertDialog] for a plain question: the main action, not the
/// danger one.
Future<void> showDefaultActionDialog(
  BuildContext context,
  String title,
  String? content,
  FutureOr Function(BuildContext context)? accept,
  String? acceptTitle,
  FutureOr Function(BuildContext context)? decline,
  String declineTitle,
) =>
    showDefaultAlertDialog(context, title, content, accept, acceptTitle, decline, declineTitle, danger: false);
