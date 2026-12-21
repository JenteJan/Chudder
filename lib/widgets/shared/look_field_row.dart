import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';

/// A row round a field that takes the selection and the typing itself (a
/// setting's number or address), marked as every other row is marked: the
/// look's wash under the mouse anywhere on it, and its focus mark - a ring, a
/// glow, or the row lit - while the field inside has the selection, however
/// it got it (a remote, Tab, a click). A press anywhere on the row puts the
/// selection in the field.
///
/// The row is never a stop of its own: the remote still has one stop per
/// row, the field's. A field inside one ([LookFieldRow.of]) draws no ring of
/// its own and turns its box over on a lit row, as a value box does.
///
/// A row is marked only once a field has said it is in it ([attach]); until
/// then it is plain content, so a row whose control is something else (a
/// button, a slider) is left as it was.
class LookFieldRow extends StatefulWidget {
  const LookFieldRow({required this.child, this.role = LookRole.row, this.focusScale, this.content, super.key});

  final Widget child;
  final LookRole role;
  final double? focusScale;
  final Color? content;

  /// The row the field at [context] sits in, if any.
  static LookFieldRowHandle? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_LookFieldRowScope>()?.handle;

  @override
  State<LookFieldRow> createState() => _LookFieldRowState();
}

/// What a field in a [LookFieldRow] tells its row: that it is there, and how
/// to give it the selection when the row is pressed.
abstract interface class LookFieldRowHandle {
  /// Says the field is in the row; [focus] gives it the selection. Detach
  /// with the same callback when the field goes.
  void attach(VoidCallback focus);
  void detach(VoidCallback focus);

  /// The field is being typed into from somewhere else - the app's own
  /// keyboard has the selection - and the row stays marked meanwhile.
  set typing(bool value);
}

class _LookFieldRowState extends State<LookFieldRow> implements LookFieldRowHandle {
  VoidCallback? _field;
  bool _focusWithin = false;
  bool _hovered = false;
  bool _typing = false;

  // The field says so while the row is being built, so the row takes it in
  // on the frame after: once per field, not on every frame.
  @override
  void attach(VoidCallback focus) {
    final first = _field == null;
    _field = focus;
    if (first) _rebuildAfterFrame();
  }

  void _rebuildAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) setState(() {});
  });

  @override
  void detach(VoidCallback focus) {
    if (_field != focus) return;
    _field = null;
    _rebuildAfterFrame();
  }

  @override
  set typing(bool value) {
    if (value != _typing && mounted) setState(() => _typing = value);
  }

  void _setFocusWithin(bool value) {
    if (value != _focusWithin) setState(() => _focusWithin = value);
  }

  void _setHovered(bool value) {
    if (value != _hovered) setState(() => _hovered = value);
  }

  @override
  Widget build(BuildContext context) {
    final field = _field != null;
    return _LookFieldRowScope(
      handle: this,
      child: Focus(
        // Only to hear the field inside take and leave the selection.
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: _setFocusWithin,
        child: MouseRegion(
          cursor: field ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => _setHovered(true),
          onExit: (_) => _setHovered(false),
          child: GestureDetector(
            // The field's own taps win: they are deeper.
            behavior: HitTestBehavior.opaque,
            onTap: field ? () => _field?.call() : null,
            child: LookButton(
              role: widget.role,
              frame: true,
              forceFocused: field && (_focusWithin || _typing),
              hovered: field && _hovered,
              focusScale: widget.focusScale,
              content: widget.content,
              height: null,
              padding: EdgeInsets.zero,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

class _LookFieldRowScope extends InheritedWidget {
  const _LookFieldRowScope({required this.handle, required super.child});

  final LookFieldRowHandle handle;

  @override
  bool updateShouldNotify(_LookFieldRowScope oldWidget) => false;
}
