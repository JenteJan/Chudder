import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/on_screen_keyboard_policy.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/keyboard/on_screen_keyboard.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/look_field_row.dart';

/// Asks a field to take the selection again, some time after it was built.
///
/// [OutlinedTextField.autoFocus] fires once, when the field is first built;
/// a field on a page that stays alive - the Search tab's, which keeps its
/// results while another tab is showing - is built once and shown many
/// times. Whoever knows when it is shown again holds one of these and asks.
class TextFieldFocusTrigger extends ChangeNotifier {
  void request() => notifyListeners();
}

class OutlinedTextField extends ConsumerStatefulWidget {
  final String? label;
  final String? subLabel;
  final FocusNode? focusNode;
  final bool autoFocus;

  /// Fires to give the field the selection the way [autoFocus] does on its
  /// first build. See [TextFieldFocusTrigger].
  final Listenable? focusTrigger;

  /// The field's corners, and its ring's. The app's small shape unless the
  /// field sits in something that clips it another way - the search bar in
  /// the library toolbar, whose corners follow its place in the row.
  final BorderRadiusGeometry? borderRadius;
  final TextEditingController? controller;
  final int maxLines;
  final Function()? onTap;
  final Function(String value)? onChanged;
  final Function(String value)? onSubmitted;
  final FutureOr<List<String>> Function(String query)? searchQuery;

  /// The pills over the app's keyboard, in place of [searchQuery]'s plain
  /// lines: asked from the empty text on, and a pill with a value is a thing
  /// to open, handed to [onKeyboardPick] once the keyboard is down.
  final FutureOr<List<KeyboardSuggestion>> Function(String query)? keyboardSuggestions;
  final void Function(KeyboardSuggestion suggestion)? onKeyboardPick;

  /// Takes the selection on to what the field fills - a search's results -
  /// and says whether there was anything to take it. Asked when a remote
  /// goes up past the app's keyboard's suggestions (the keys step aside), and
  /// when the keyboard is closed with its main action or back. Without it,
  /// or when it says no, the field has the selection.
  final bool Function()? onKeyboardUpToPage;
  final List<String>? autoFillHints;
  final List<TextInputFormatter>? inputFormatters;
  final bool autocorrect;
  final TextStyle? style;
  final double borderWidth;
  final Color? fillColor;
  final TextAlign textAlign;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final InputDecoration? decoration;
  final String? placeHolder;
  /// Keeps the label above the field, so [placeHolder] shows while the
  /// field is still empty and unselected.
  final bool showPlaceHolderUnfocused;
  final String? suffix;
  final String? errorText;
  final bool? enabled;

  /// On a remote, the selection goes straight into the text, with the
  /// platform's or a hardware keyboard, instead of stopping on the box first
  /// for OK to open the app's keyboard. For a search box inside a panel that
  /// arrows move through (a filter popover): the arrows leave the text, and
  /// typing filters at once.
  final bool typeDirectly;

  const OutlinedTextField({
    this.label,
    this.subLabel,
    this.focusNode,
    this.autoFocus = false,
    this.focusTrigger,
    this.borderRadius,
    this.controller,
    this.maxLines = 1,
    this.onTap,
    this.onChanged,
    this.onSubmitted,
    this.searchQuery,
    this.keyboardSuggestions,
    this.onKeyboardPick,
    this.onKeyboardUpToPage,
    this.fillColor,
    this.style,
    this.borderWidth = 1,
    this.textAlign = TextAlign.start,
    this.autoFillHints,
    this.inputFormatters,
    this.autocorrect = true,
    this.keyboardType,
    this.textInputAction,
    this.errorText,
    this.placeHolder,
    this.showPlaceHolderUnfocused = false,
    this.decoration,
    this.suffix,
    this.enabled,
    this.typeDirectly = false,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _OutlinedTextFieldState();
}

class _OutlinedTextFieldState extends ConsumerState<OutlinedTextField> {
  late final bool _ownsController = widget.controller == null;
  late final TextEditingController controller = widget.controller ?? TextEditingController();
  late final bool _ownsTextFocus = widget.focusNode == null;
  late final FocusNode _textFocus = widget.focusNode ?? FocusNode();
  late final FocusNode _wrapperFocus = FocusNode()
    ..addListener(() {
      setState(() {
        hasFocus = _wrapperFocus.hasFocus;
        if (hasFocus) {
          context.ensureVisible();
          if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer) {
            _textFocus.requestFocus();
          }
        }
      });
    });

  bool hasFocus = false;
  bool keyboardFocus = false;

  /// The settings row this field is the control of: it marks the whole row
  /// while the field has the selection, so the field draws no ring of its
  /// own, and a press on the row puts the selection here.
  LookFieldRowHandle? _row;

  void _setKeyboardFocus(bool value) {
    setState(() => keyboardFocus = value);
    _row?.typing = value;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final row = LookFieldRow.of(context);
    if (row == _row) return;
    _row?.detach(focus);
    _row = row?..attach(focus);
  }

  @override
  void didUpdateWidget(covariant OutlinedTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.focusTrigger, widget.focusTrigger)) {
      oldWidget.focusTrigger?.removeListener(focus);
      widget.focusTrigger?.addListener(focus);
    }
  }

  @override
  void dispose() {
    closeKeyboardFor(controller);
    _row?.detach(focus);
    _obscured.dispose();
    widget.focusTrigger?.removeListener(focus);
    _textFocus.removeListener(_textFocusChanged);
    if (_ownsTextFocus) {
      _textFocus.dispose();
    }
    if (_ownsController) {
      controller.dispose();
    }
    _wrapperFocus.dispose();
    super.dispose();
  }

  /// Whether Select opens the app's own on-screen keyboard rather than putting
  /// the caret in the field. [OnScreenKeyboardPolicy] decides, from what is
  /// in hand; [event] is the key that selects, when there is one.
  bool _useCustomKeyboard({required bool watch, KeyEvent? event}) =>
      !widget.typeDirectly && OnScreenKeyboardPolicy.opens(context, ref, event: event, watch: watch);

  /// Gives the field the selection: on a pad with the app's own keyboard the
  /// wrapper that opens it on Select, otherwise the text itself, with its
  /// caret and whatever keyboard the platform brings.
  void focus() {
    if (!mounted) return;
    // Not on a page that is out of sight under another: nothing there is
    // being asked to type into, and the platform's keyboard came up over
    // the page on top.
    if (ModalRoute.isCurrentOf(context) == false) return;
    if (_useCustomKeyboard(watch: false)) {
      _wrapperFocus.requestFocus();
    } else {
      _textFocus.requestFocus();
    }
  }

  void _textFocusChanged() {
    if (!mounted) return;
    // The device's keyboard is done with once the field lets go.
    if (!_textFocus.hasFocus && _deviceKeyboard) _deviceKeyboard = false;
    setState(() {});
  }

  /// A password's dots, switched off by the eye in the field or by the key
  /// on the app's keyboard.
  late final ValueNotifier<bool> _obscured = ValueNotifier(true)..addListener(_obscuredChanged);
  void _obscuredChanged() {
    if (mounted) setState(() {});
  }

  void _toggle() => _obscured.value = !_obscured.value;

  /// The device's own keyboard was asked for from the app's: the field takes
  /// typing itself until it lets go of the selection.
  bool _deviceKeyboard = false;

  /// Opens the app's keyboard for this field, or brings its keys back when
  /// it is up already with them stepped aside, and afterwards puts the
  /// selection where the way it was closed says.
  Future<void> _openKeyboard() async {
    if (showKeyboardAgainFor(controller)) return;
    _setKeyboardFocus(true);
    final outcome = await openKeyboard(
      context,
      controller,
      inputType: widget.keyboardType,
      inputAction: widget.textInputAction,
      searchQuery: widget.searchQuery,
      suggestions: widget.keyboardSuggestions,
      onUpToPage: widget.onKeyboardUpToPage,
      obscured: widget.keyboardType == TextInputType.visiblePassword ? _obscured : null,
      onChanged: () => widget.onChanged?.call(controller.text),
    );
    if (!mounted) return;
    _setKeyboardFocus(false);
    switch (outcome) {
      case KeyboardUseDevice():
        setState(() => _deviceKeyboard = true);
        _textFocus.requestFocus();
        return;
      case null:
        return;
      case KeyboardPicked(:final suggestion):
        widget.onSubmitted?.call(controller.text);
        // Back on the field first: a page opened from the pick takes the
        // selection from here, and coming back finds it on the field.
        _wrapperFocus.requestFocus();
        widget.onKeyboardPick?.call(suggestion);
      case KeyboardLeftToPage():
        widget.onSubmitted?.call(controller.text);
      case KeyboardDone() || KeyboardDismissed():
        // Back is not done: a password backed out of does not sign in, a
        // search backed out of is not remembered.
        if (outcome is KeyboardDone) widget.onSubmitted?.call(controller.text);
        // On to what was typed for - the results - once they are there.
        if (widget.onKeyboardUpToPage?.call() ?? false) return;
        _wrapperFocus.requestFocus();
    }
  }

  /// [ink], when given, for the hint and the unit after the value too: the
  /// field's words on its box turned over (see [build]).
  InputDecoration _bare(Color? ink, InputDecoration decoration) => decoration.copyWith(
    hintStyle: ink == null
        ? null
        : (decoration.hintStyle ?? const TextStyle()).copyWith(color: ink.withValues(alpha: 0.6)),
    suffixStyle: ink == null
        ? null
        : (decoration.suffixStyle ?? const TextStyle()).copyWith(color: ink.withValues(alpha: 0.8)),
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
    disabledBorder: InputBorder.none,
    errorBorder: InputBorder.none,
    focusedErrorBorder: InputBorder.none,
  );

  Color getColor() {
    if (widget.errorText != null) return Theme.of(context).colorScheme.errorContainer;
    // The button look's field: glass's frosted pane, spotlight's quiet tint,
    // classic's as it was.
    final look = ButtonLookData.of(context);
    return switch (look.look) {
      ButtonLook.classic => Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      ButtonLook.glass || ButtonLook.spotlight => look.secondaryFill,
    };
  }

  @override
  void initState() {
    super.initState();
    if (widget.typeDirectly) {
      // No stop on the box: the ring follows the text's own focus.
      _wrapperFocus.canRequestFocus = false;
    }
    _textFocus.addListener(_textFocusChanged);
    widget.focusTrigger?.addListener(focus);
    if (widget.autoFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) => focus());
    }
  }

  @override
  Widget build(BuildContext context) {
    final isPasswordField = widget.keyboardType == TextInputType.visiblePassword;
    // Under another page of its navigator. Read here so the field is built
    // again as that changes. See the ExcludeFocus below.
    final covered = ModalRoute.isCurrentOf(context) == false;
    final useCustomKeyboard = _useCustomKeyboard(watch: true);
    final theme = Theme.of(context);
    final look = ButtonLookData.of(context);
    // On a lit row (its field has the selection, in spotlight) the box turns
    // over as a value box does: the row's dark ink as its fill, the row's
    // light as its words. In its own colours it was light on light.
    final turned = look.isLitInk(DefaultTextStyle.of(context).style.color);
    final ink = turned ? look.focusFill : theme.colorScheme.onSurface;

    final textField = TextField(
      controller: controller,
      onChanged: widget.onChanged,
      focusNode: _textFocus,
      onTap: widget.onTap,
      readOnly: useCustomKeyboard && !_deviceKeyboard,
      autofillHints: widget.autoFillHints,
      keyboardType: widget.keyboardType,
      autocorrect: widget.autocorrect,
      onSubmitted: widget.onSubmitted != null
          ? (value) {
              widget.onSubmitted?.call(value);
              if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) return;
              Future.microtask(() async {
                await Future.delayed(const Duration(milliseconds: 125));
                _wrapperFocus.requestFocus();
              });
            }
          : null,
      textInputAction: widget.textInputAction,
      obscureText: isPasswordField ? _obscured.value : false,
      style: turned ? (widget.style ?? const TextStyle()).copyWith(color: ink) : widget.style,
      cursorColor: turned ? ink : null,
      maxLines: widget.maxLines,
      inputFormatters: widget.inputFormatters,
      textAlign: widget.textAlign,
      canRequestFocus: true,
      // The box round the field is this widget's own, drawn below in the
      // button look's way; the text field inside is always bare - no fill, no
      // border - whatever decoration a caller brings (hints, icons) and
      // whatever the theme's input decoration says, or there were two boxes.
      decoration: _bare(turned ? ink : null, widget.decoration ??
          InputDecoration(
            labelText: widget.label,
            suffix: widget.suffix != null
                ? Padding(
                    // A gap from the value too: "30Seconds" ran together.
                    padding: const EdgeInsets.only(left: 4, right: 6),
                    child: Text(widget.suffix!),
                  )
                : null,
            hintText: widget.placeHolder,
            floatingLabelBehavior: widget.showPlaceHolderUnfocused ? FloatingLabelBehavior.always : null,
            hintStyle: widget.showPlaceHolderUnfocused
                ? TextStyle(color: ink.withValues(alpha: 0.35))
                : null,
            // errorText: widget.errorText,
            suffixIcon: isPasswordField
                ? IconButton(
                    onPressed: _toggle,
                    iconSize: 16.0,
                    icon: Icon(_obscured.value ? Icons.visibility : Icons.visibility_off),
                  )
                : null,
          )),
    );

    // Up and down leave a one-line field for the row above or below, as they
    // leave everything else. The text field took them to jump its caret to
    // either end, and arrow keys that reached a search field never got out:
    // the selection sat in it and the chips under it could not be reached.
    //
    // Taken over as the text field's own caret move, not as the keys: a
    // field whose page does something with them - the search's suggestions,
    // the language picker's first result - still gets them first, and only
    // what the field itself would have done turns into leaving it. The move
    // is asked from the field's own stop - the text inside it is kept out of
    // the traversal, and a search from there started the page over.
    // The caret the app's keyboard types at, drawn while it is up: the text
    // itself is not focused then, the keys are.
    final typedField = KeyboardCaret(
      controller: controller,
      visible: keyboardFocus,
      color: ink,
      child: textField,
    );
    final lineField = widget.maxLines != 1 || widget.typeDirectly
        ? typedField
        : Actions(
            actions: {
              ExtendSelectionVerticallyToAdjacentLineIntent: _LeaveLineAction(
                (direction) => FocusTraversalGroup.of(context).inDirection(_wrapperFocus, direction),
              ),
            },
            child: typedField,
          );

    final given = widget.decoration;
    final hasLabel = given != null ? (given.labelText != null || given.label != null) : widget.label != null;
    // A bare one-line field (a search) is a pill in the pill looks, like the
    // round buttons beside it; it was a 14 px box there, the one square thing
    // in glass's search row. A labelled form field keeps the row's corners.
    final pill = look.look != ButtonLook.classic && !hasLabel && widget.maxLines == 1;
    final borderRadius =
        widget.borderRadius ??
        (look.look == ButtonLook.classic
            ? FladderTheme.smallShape.borderRadius
            : BorderRadius.circular(pill ? 999 : look.rowRadius));
    return Column(
      children: [
        FocusRing(
          // In a row that marks itself for it, the row's mark is the field's.
          visible: _row == null && (hasFocus || keyboardFocus || (widget.typeDirectly && _textFocus.hasFocus)),
          borderRadius: borderRadius,
          duration: const Duration(milliseconds: 175),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 175),
            decoration: BoxDecoration(
              // Always the box: a caller's decoration only brings hints and
              // icons. It used to drop the fill, so search fields that set a
              // hint looked unlike every other field.
              color: turned ? look.focusContent : widget.fillColor ?? getColor(),
              borderRadius: borderRadius,
            ),
            // Glass's hairline, painted over the box so it adds no size.
            foregroundDecoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(color: (turned ? null : look.secondaryBorder) ?? Colors.transparent),
            ),
            // The text stands as far in from the box's edge as a button's
            // label does; 8 put it nearly on the edge beside everything else.
            //
            // A labelled field gets a little room over its floating label:
            // a borderless field puts the label at the very top of its
            // content, 3 px from the box's edge.
            child: Padding(
              padding: EdgeInsets.fromLTRB(14, hasLabel ? 6 : 0, 14, hasLabel ? 2 : 0),
              child: IgnorePointer(
                ignoring: widget.enabled == false,
                child: KeyboardListener(
                  focusNode: _wrapperFocus,
                  onKeyEvent: (KeyEvent event) async {
                    // A controller's OK is a pad's before the layout has
                    // heard of it.
                    if (widget.typeDirectly ||
                        (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad && !PadKeys.fromController(event))) {
                      return;
                    }
                    // OK on the field while its keyboard is up with the keys
                    // stepped aside brings them back.
                    if (keyboardFocus) {
                      if (event is KeyDownEvent && acceptKeys.contains(event.logicalKey)) {
                        showKeyboardAgainFor(controller);
                      }
                      return;
                    }
                    if (event is KeyDownEvent && acceptKeys.contains(event.logicalKey)) {
                      if (_textFocus.hasFocus) {
                        // A controller's OK in a field the arrows had put
                        // the caret in: it cannot type there, so the keys.
                        if (!_deviceKeyboard &&
                            PadKeys.fromController(event) &&
                            _useCustomKeyboard(watch: false, event: event)) {
                          await _openKeyboard();
                        } else {
                          _wrapperFocus.requestFocus();
                        }
                      } else if (_wrapperFocus.hasFocus) {
                        if (!_deviceKeyboard && _useCustomKeyboard(watch: false, event: event)) {
                          await _openKeyboard();
                        } else {
                          _textFocus.requestFocus();
                        }
                      }
                    }
                  },
                  // The text can only be focused while its page is the one
                  // on top. A page another opened over keeps its last focus,
                  // to hand back once it is on top again - and a field it
                  // handed back opened the keyboard: a phone's came up over
                  // the film opened from a search, and again on the way back
                  // to the search. Shut out while covered, the field is let
                  // go of and dropped from that memory; the box round it
                  // (a remote's stop) is not.
                  child: ExcludeFocus(
                    excluding: covered,
                    child: widget.typeDirectly ? lineField : ExcludeFocusTraversal(child: lineField),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.subLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 14, right: 14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.subLabel!,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        AnimatedFadeSize(
          child: widget.errorText != null
              ? Container(
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.only(top: 4, left: 14, right: 14),
                  child: Text(
                    widget.errorText ?? "",
                    style:
                        Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.error),
                  ),
                )
              : Container(),
        ),
      ],
    );
  }
}

/// Up or down out of a one-line field, in place of the caret's jump to
/// either end. With shift held the selection still grows as it did.
/// See [_OutlinedTextFieldState.build].
class _LeaveLineAction extends ContextAction<ExtendSelectionVerticallyToAdjacentLineIntent> {
  _LeaveLineAction(this.leave);

  final bool Function(TraversalDirection direction) leave;

  @override
  bool isEnabled(ExtendSelectionVerticallyToAdjacentLineIntent intent, [BuildContext? context]) =>
      intent.collapseSelection || (callingAction?.isActionEnabled ?? false);

  @override
  Object? invoke(ExtendSelectionVerticallyToAdjacentLineIntent intent, [BuildContext? context]) {
    if (!intent.collapseSelection) return callingAction?.invoke(intent);
    return leave(intent.forward ? TraversalDirection.down : TraversalDirection.up);
  }
}
