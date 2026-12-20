import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/util/localization_helper.dart';

/// Something to do about an empty list: clear the filters, open the
/// downloads, try again.
class EmptyStateAction {
  const EmptyStateAction({
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
    this.autofocus = false,
    this.buttonKey,
  });

  final String label;
  final IconData? icon;

  /// Null shows it, unavailable for now.
  final VoidCallback? onTap;

  /// The one thing the page most wants done, in the look's main colour.
  final bool primary;

  /// Where a remote starts, on a page that is nothing but this state.
  final bool autofocus;

  final Key? buttonKey;
}

/// What a list, grid or page shows when there is nothing in it: an icon, a
/// title saying what is missing, an optional hint saying why or what to do,
/// the actions that help, and anything else below them ([footer]).
///
/// The one empty state for the whole app. Each page used to roll its own: a
/// bare line of small text on one, an icon and a paragraph on the next, a
/// different size of either on a third - and none of them said what the
/// search was or offered a way out.
///
/// [dense] is the same thing for a dialog, a picker or a panel: a smaller
/// icon without its disc, less room around it.
class EmptyState extends StatelessWidget {
  const EmptyState({
    required this.icon,
    required this.title,
    this.hint,
    this.actions = const [],
    this.footer,
    this.dense = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final List<EmptyStateAction> actions;
  final Widget? footer;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = this.hint;
    final footer = this.footer;
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: dense
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 20)
            : const EdgeInsets.fromLTRB(32, 28, 32, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: dense ? 6 : 10,
            children: [
              if (dense)
                Icon(icon, size: 24, color: muted)
              else
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, shape: BoxShape.circle),
                  child: Icon(icon, size: 30, color: muted),
                ),
              Text(
                title,
                style: dense ? theme.textTheme.titleSmall : theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              if (hint != null && hint.isNotEmpty)
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: (dense ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium)?.copyWith(color: muted),
                ),
              if (actions.isNotEmpty) ...[
                SizedBox(height: dense ? 2 : 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final action in actions)
                      LookButton(
                        key: action.buttonKey,
                        role: action.primary ? LookRole.primary : LookRole.secondary,
                        autofocus: action.autofocus,
                        onTap: action.onTap,
                        icon: action.icon == null ? null : Icon(action.icon),
                        child: Text(action.label),
                      ),
                  ],
                ),
              ],
              ?footer,
            ],
          ),
        ),
      ),
    );
  }
}

/// The empty state of a search or a filtered list that found nothing: what
/// was searched for, when something was, and the way back to everything when
/// filters are on ([onClearFilters]). Without a query or filters, the plain
/// "nothing here".
EmptyState noResultsState(BuildContext context, {String query = '', VoidCallback? onClearFilters, bool dense = false}) {
  final localized = context.localized;
  final searched = query.trim().isNotEmpty;
  return EmptyState(
    dense: dense,
    icon: searched ? IconsaxPlusLinear.search_normal_1 : IconsaxPlusLinear.filter_search,
    title: searched
        ? localized.searchNothingFor(query.trim())
        : onClearFilters != null
        ? localized.filtersNothingTitle
        : localized.noResults,
    hint: !searched
        ? null
        : onClearFilters != null
        ? localized.searchNothingHint
        : localized.searchNothingSpellingHint,
    actions: [
      if (onClearFilters != null)
        EmptyStateAction(label: localized.disableFilters, icon: IconsaxPlusLinear.filter_remove, onTap: onClearFilters),
    ],
  );
}

/// Which of its four faces a list or page shows.
enum ContentState { loading, error, empty, content }

/// The one rule for picking it: content whenever there is any, even while
/// more is on its way; with none, loading for as long as it is coming, then
/// the error if it failed, else empty. "Nothing here" showing for the moment
/// before the first page had even been asked for read as the library being
/// empty.
ContentState contentStateOf({required bool isEmpty, required bool loading, bool failed = false}) {
  if (!isEmpty) return ContentState.content;
  if (loading) return ContentState.loading;
  if (failed) return ContentState.error;
  return ContentState.empty;
}

/// [contentStateOf] for an [AsyncValue]: failed only when it holds an error and
/// no value to show instead.
ContentState contentStateOfAsync<T>(AsyncValue<T> value, {required bool Function(T value) isEmpty}) {
  final data = value.value;
  return contentStateOf(
    isEmpty: data == null || isEmpty(data),
    loading: value.isLoading && data == null,
    failed: value.hasError,
  );
}

/// Shows the face [state] picks. [loading] defaults to a spinner, [error] to
/// the empty state, [empty] to nothing.
class ContentStateSwitch extends StatelessWidget {
  const ContentStateSwitch({
    required this.state,
    required this.content,
    this.empty,
    this.loading,
    this.error,
    super.key,
  });

  final ContentState state;
  final WidgetBuilder content;
  final WidgetBuilder? empty;
  final WidgetBuilder? loading;
  final WidgetBuilder? error;

  @override
  Widget build(BuildContext context) => switch (state) {
    ContentState.content => content(context),
    ContentState.loading =>
      loading?.call(context) ??
          const Center(
            child: Padding(padding: EdgeInsets.all(24), child: LookSpinner()),
          ),
    ContentState.error => (error ?? empty)?.call(context) ?? const SizedBox.shrink(),
    ContentState.empty => empty?.call(context) ?? const SizedBox.shrink(),
  };
}
