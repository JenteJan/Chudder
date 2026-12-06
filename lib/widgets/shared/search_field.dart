import 'dart:async';

import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/back_clears_search.dart';
import 'package:chudder/widgets/keyboard/slide_in_keyboard.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';

/// The app's search field, one for every page that searches: the
/// magnifier at its start, a clear button at its end while something is
/// typed, and back emptying it before it leaves the page (see
/// [BackClearsSearch]). Each page built its own, and each had a different
/// part missing - one had no clear button, one no icon, one cleared on back
/// and another left the page with the search still in it.
///
/// [onCleared] is what the page does when the field is emptied by the clear
/// button or by back: the text is gone already.
class SearchField extends StatelessWidget {
  const SearchField({
    required this.controller,
    required this.onCleared,
    this.onChanged,
    this.onSubmitted,
    this.focusNode,
    this.autoFocus = false,
    this.focusTrigger,
    this.hint,
    this.label,
    this.contentPadding,
    this.searchQuery,
    this.keyboardSuggestions,
    this.onKeyboardPick,
    this.onKeyboardLeftToPage,
    this.typeDirectly = false,
    this.dense = false,
    this.fillColor,
    super.key,
  });

  final TextEditingController controller;
  final VoidCallback onCleared;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autoFocus;
  final Listenable? focusTrigger;

  /// What the empty field says; "Search..." when null.
  final String? hint;

  /// A label above the field instead of only the hint inside it.
  final String? label;
  final EdgeInsetsGeometry? contentPadding;

  /// See [OutlinedTextField.searchQuery] and the keyboard parameters after it.
  final FutureOr<List<String>> Function(String query)? searchQuery;
  final FutureOr<List<KeyboardSuggestion>> Function(String query)?
  keyboardSuggestions;
  final void Function(KeyboardSuggestion suggestion)? onKeyboardPick;
  final bool Function()? onKeyboardLeftToPage;

  /// See [OutlinedTextField.typeDirectly]: a remote types into it without
  /// opening the app's keyboard first (a filter list's own search).
  final bool typeDirectly;

  /// Tighter, for a field inside a popover.
  final bool dense;

  /// The box's fill, for a field over artwork (see [OutlinedTextField.fillColor]).
  final Color? fillColor;

  @override
  Widget build(BuildContext context) {
    final hintText = hint ?? '${context.localized.search}...';
    return BackClearsSearch(
      controller: controller,
      onClear: onCleared,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => OutlinedTextField(
          controller: controller,
          focusNode: focusNode,
          autoFocus: autoFocus,
          focusTrigger: focusTrigger,
          label: label,
          textInputAction: TextInputAction.search,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          searchQuery: searchQuery,
          keyboardSuggestions: keyboardSuggestions,
          onKeyboardPick: onKeyboardPick,
          onKeyboardLeftToPage: onKeyboardLeftToPage,
          typeDirectly: typeDirectly,
          fillColor: fillColor,
          placeHolder: hintText,
          decoration: InputDecoration(
            hintText: hintText,
            contentPadding: contentPadding,
            isDense: dense,
            // The field's own text colour: left to the theme, spotlight's lit
            // foreground (near-black) leaked onto the focused field, which
            // stays dark.
            prefixIcon: Icon(
              IconsaxPlusLinear.search_normal_1,
              color: Theme.of(
                context,
              ).colorScheme.onSurface.withValues(alpha: 0.7),
            ),
            // For a pointer or a finger only: on a remote, back clears, and
            // a stop between the field and what is below it was in the way.
            suffixIcon: controller.text.isEmpty
                ? null
                : ExcludeFocus(
                    child: LookIconButton(
                      tooltip: context.localized.clear,
                      onTap: () {
                        controller.clear();
                        onCleared();
                      },
                      icon: const Icon(LookCloseButton.glyph),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
