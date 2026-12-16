import 'package:flutter/material.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';

/// Something to do about an empty list: clear the filters, open the
/// downloads, try again.
class EmptyStateAction {
  const EmptyStateAction({required this.label, required this.onTap, this.icon});

  final String label;
  final IconData? icon;
  final VoidCallback onTap;
}

/// What a list, grid or page shows when there is nothing in it: an icon, a
/// title saying what is missing, an optional hint saying why or what to do,
/// and an optional action.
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
    this.action,
    this.dense = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? hint;
  final EmptyStateAction? action;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final action = this.action;
    final hint = this.hint;
    final muted = theme.colorScheme.onSurfaceVariant;
    return Center(
      child: Padding(
        padding: dense ? const EdgeInsets.symmetric(horizontal: 16, vertical: 20) : const EdgeInsets.fromLTRB(32, 28, 32, 28),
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
              if (action != null) ...[
                SizedBox(height: dense ? 2 : 4),
                LookButton(
                  role: LookRole.secondary,
                  onTap: action.onTap,
                  icon: action.icon == null ? null : Icon(action.icon),
                  child: Text(action.label),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Which of its four faces a list or page shows.
enum LoadState { loading, error, empty, content }

/// The one rule for picking it: content whenever there is any, even while
/// more is on its way; with none, loading for as long as it is coming, then
/// the error if it failed, else empty. "Nothing here" showing for the moment
/// before the first page had even been asked for read as the library being
/// empty.
LoadState loadStateOf({required bool isEmpty, required bool loading, bool failed = false}) {
  if (!isEmpty) return LoadState.content;
  if (loading) return LoadState.loading;
  if (failed) return LoadState.error;
  return LoadState.empty;
}

/// Shows the face [state] picks. [loading] defaults to a spinner, [error] to
/// the empty state, [empty] to nothing.
class LoadStateSwitch extends StatelessWidget {
  const LoadStateSwitch({
    required this.state,
    required this.content,
    this.empty,
    this.loading,
    this.error,
    super.key,
  });

  final LoadState state;
  final WidgetBuilder content;
  final WidgetBuilder? empty;
  final WidgetBuilder? loading;
  final WidgetBuilder? error;

  @override
  Widget build(BuildContext context) => switch (state) {
        LoadState.content => content(context),
        LoadState.loading =>
          loading?.call(context) ?? const Center(child: Padding(padding: EdgeInsets.all(24), child: LookSpinner())),
        LoadState.error => (error ?? empty)?.call(context) ?? const SizedBox.shrink(),
        LoadState.empty => empty?.call(context) ?? const SizedBox.shrink(),
      };
}
