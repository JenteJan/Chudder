import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/screens/shared/animated_fade_size.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/widgets/shared/focus_ring.dart';
import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';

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

  /// Richer lines than [searchQuery]'s for the app's keyboard: a picture, a
  /// line under the title, and a thing to open. One with a value picked is
  /// handed to [onKeyboardPick] once the keyboard is down.
  final FutureOr<List<KeyboardSuggestion>> Function(String query)? keyboardSuggestions;
  final void Function(KeyboardSuggestion suggestion)? onKeyboardPick;

  /// Takes the selection when right is pressed off the app's keyboard's
  /// right edge: the page beside it. False when there was nothing to take it,
  /// and the field has it back.
  final bool Function()? onKeyboardLeftToPage;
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
    this.onKeyboardLeftToPage,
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
  /// the caret in the field: a television's remote, which has no keys to type
  /// with, unless the system keyboard was asked for. A desk steered with the
  /// arrow keys types on its own keyboard.
  bool _useCustomKeyboard({required bool watch}) {
    if (widget.typeDirectly) return false;
    if (AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad || !AdaptiveLayout.televisionOf(context)) {
      return false;
    }
    final systemSelector = clientSettingsProvider.select((value) => value.useSystemIME);
    return !(watch ? ref.watch(systemSelector) : ref.read(systemSelector));
  }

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
    if (mounted) setState(() {});
  }

  bool _obscureText = true;
  void _toggle() {
    setState(() {
      _obscureText = !_obscureText;
    });
  }

  InputDecoration _bare(InputDecoration decoration) => decoration.copyWith(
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
      _textFocus.addListener(_textFocusChanged);
    }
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

    final textField = TextField(
      controller: controller,
      onChanged: widget.onChanged,
      focusNode: _textFocus,
      onTap: widget.onTap,
      readOnly: useCustomKeyboard,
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
      obscureText: isPasswordField ? _obscureText : false,
      style: widget.style,
      maxLines: widget.maxLines,
      inputFormatters: widget.inputFormatters,
      textAlign: widget.textAlign,
      canRequestFocus: true,
      // The box round the field is this widget's own, drawn below in the
      // button look's way; the text field inside is always bare - no fill, no
      // border - whatever decoration a caller brings (hints, icons) and
      // whatever the theme's input decoration says, or there were two boxes.
      decoration: _bare(widget.decoration ??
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
                ? TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.35))
                : null,
            // errorText: widget.errorText,
            suffixIcon: isPasswordField
                ? IconButton(
                    onPressed: _toggle,
                    iconSize: 16.0,
                    icon: Icon(_obscureText ? Icons.visibility : Icons.visibility_off),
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
    final lineField = widget.maxLines != 1 || widget.typeDirectly
        ? textField
        : Actions(
            actions: {
              ExtendSelectionVerticallyToAdjacentLineIntent: _LeaveLineAction(
                (direction) => FocusTraversalGroup.of(context).inDirection(_wrapperFocus, direction),
              ),
            },
            child: textField,
          );

    final given = widget.decoration;
    final hasLabel = given != null ? (given.labelText != null || given.label != null) : widget.label != null;
    final look = ButtonLookData.of(context);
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
          visible: hasFocus || keyboardFocus || (widget.typeDirectly && _textFocus.hasFocus),
          borderRadius: borderRadius,
          duration: const Duration(milliseconds: 175),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 175),
            decoration: BoxDecoration(
              // Always the box: a caller's decoration only brings hints and
              // icons. It used to drop the fill, so search fields that set a
              // hint looked unlike every other field.
              color: widget.fillColor ?? getColor(),
              borderRadius: borderRadius,
            ),
            // Glass's hairline, painted over the box so it adds no size.
            foregroundDecoration: BoxDecoration(
              borderRadius: borderRadius,
              border: Border.all(color: look.secondaryBorder ?? Colors.transparent),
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
                    if (widget.typeDirectly ||
                        keyboardFocus ||
                        AdaptiveLayout.inputDeviceOf(context) != InputDevice.dPad) {
                      return;
                    }
                    if (event is KeyDownEvent && acceptKeys.contains(event.logicalKey)) {
                      if (_textFocus.hasFocus) {
                        _wrapperFocus.requestFocus();
                      } else if (_wrapperFocus.hasFocus) {
                        if (useCustomKeyboard) {
                          final outcome = await openKeyboard(
                            context,
                            controller,
                            inputType: widget.keyboardType,
                            inputAction: widget.textInputAction,
                            searchQuery: widget.searchQuery,
                            suggestions: widget.keyboardSuggestions,
                            canLeaveRight: widget.onKeyboardLeftToPage != null,
                            onChanged: () {
                              widget.onChanged?.call(controller.text);
                            },
                          );
                          if (!mounted) return;
                          widget.onSubmitted?.call(controller.text);
                          setState(() {
                            keyboardFocus = false;
                          });
                          // Back on the field first, then on to wherever the
                          // keyboard was left for: a page opened from it
                          // takes the selection from here, and coming back
                          // finds it on the field.
                          if (outcome is KeyboardLeftToPage && (widget.onKeyboardLeftToPage?.call() ?? false)) {
                            return;
                          }
                          _wrapperFocus.requestFocus();
                          if (outcome case KeyboardPicked(:final suggestion)) widget.onKeyboardPick?.call(suggestion);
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
