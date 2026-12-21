import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

/// A whole number to type in, with its unit after it ("30 Seconds"): as wide
/// as four digits and the unit, in the same weight and height as the value
/// pills of the rows beside it. A fixed box clipped "30" to "3" behind a long
/// unit.
///
/// Shows [value], or what is typed into [controller] when one is given. Its
/// own controller lives as long as the field: one made in build was a new
/// one each rebuild, which threw away what was being typed and was never
/// disposed.
class IntInputField extends ConsumerStatefulWidget {
  final int? value;
  final TextEditingController? controller;
  final String? placeHolder;
  final String? suffix;
  final Function(int? value)? onSubmitted;

  /// Every change as it is typed, null while the field is empty.
  final ValueChanged<int?>? onChanged;
  const IntInputField({
    this.value,
    this.controller,
    this.suffix,
    this.placeHolder,
    this.onSubmitted,
    this.onChanged,
    super.key,
  });

  /// How many digits the box has room for.
  static const int digits = 4;

  @override
  ConsumerState<IntInputField> createState() => _IntInputFieldState();
}

class _IntInputFieldState extends ConsumerState<IntInputField> {
  late final TextEditingController _own = TextEditingController(text: (widget.value ?? 0).toString());
  final _focus = FocusNode();

  TextEditingController get _controller => widget.controller ?? _own;

  @override
  void didUpdateWidget(covariant IntInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new value from outside, while nobody is typing in it.
    final text = (widget.value ?? 0).toString();
    if (widget.value != oldWidget.value && !_focus.hasFocus && _own.text != text) _own.text = text;
  }

  @override
  void dispose() {
    _own.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final suffix = widget.suffix;
    final placeHolder = widget.placeHolder;
    final onSubmitted = widget.onSubmitted;
    final theme = Theme.of(context);
    final style = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // The unit's colour is the field's for what follows the value (its
    // suffix style): the quieter ink, or the light one on a lit row's box.
    final unitStyle = TextStyle(
      fontSize: style?.fontSize,
      height: style?.height,
      letterSpacing: style?.letterSpacing,
      fontFamily: style?.fontFamily,
      fontFamilyFallback: style?.fontFamilyFallback,
      fontWeight: FontWeight.w500,
      fontFeatures: style?.fontFeatures,
    );
    double widthOf(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final unit = suffix;
    // The field's own inset (14 a side), the digits, and the unit with its
    // gap; a hair over so the caret never pushes a digit out.
    final width = 28 + widthOf('0' * IntInputField.digits, style) + (unit == null ? 0 : 6 + widthOf(unit, unitStyle)) + 4;
    return SizedBox(
      width: width,
      child: OutlinedTextField(
        controller: _controller,
        focusNode: _focus,
        keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        textInputAction: TextInputAction.done,
        onChanged: widget.onChanged == null ? null : (value) => widget.onChanged!(int.tryParse(value)),
        onSubmitted: (value) => onSubmitted?.call(int.tryParse(value)),
        textAlign: TextAlign.end,
        style: style,
        borderRadius: ButtonLookData.of(context).radiusFor(LookRole.secondary),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          hintText: placeHolder,
          suffix: unit == null
              ? null
              : Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: Text(unit, style: unitStyle),
                ),
        ),
      ),
    );
  }
}

Future<void> openSimpleTextInput(
  BuildContext context,
  String? value,
  Function(String result) onChanged,
  String title,
  String description, {
  TextInputType keyboardType = TextInputType.url,
  String placeHolder = "http://192.168.1.1:8096, 192.168.1.1:8096",
}) {
  return showAnchoredDialog(
    context: context,
    width: 420,
    builder: (context) => _TextInputFieldDialog(
      value: value,
      title: title,
      description: description,
      onChanged: onChanged,
      keyboardType: keyboardType,
      placeHolder: placeHolder,
    ),
  );
}

class _TextInputFieldDialog extends ConsumerStatefulWidget {
  final String? value;
  final String title;
  final String description;
  final Function(String result) onChanged;
  final TextInputType keyboardType;
  final String placeHolder;
  const _TextInputFieldDialog({
    this.value,
    required this.title,
    required this.description,
    required this.onChanged,
    required this.keyboardType,
    required this.placeHolder,
  });

  @override
  ConsumerState<_TextInputFieldDialog> createState() => _TextInputFieldDialogState();
}

class _TextInputFieldDialogState extends ConsumerState<_TextInputFieldDialog> {
  // The dialog's for as long as it is open: made in build, a rebuild threw
  // away what had been typed.
  late final _text = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final description = widget.description;
    return LookDialog(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(title, style: LookPanel.titleStyle(context)),
            ),
            Text(
              description,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const Divider(),
            ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(6),
              children: [
                OutlinedTextField(
                  controller: _text,
                  keyboardType: widget.keyboardType,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (value) {
                    widget.onChanged.call(value);
                    context.pop();
                  },
                  textAlign: TextAlign.start,
                  placeHolder: widget.placeHolder,
                )
              ],
            ),
          ],
        ),
      ),
    );
  }
}
