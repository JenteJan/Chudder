import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/library_filter_model.dart';
import 'package:chudder/models/library_filters_model.dart';
import 'package:chudder/providers/library_search_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/library_search/widgets/library_label_chip.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/map_bool_helper.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

Future<void> showSavedFilters(
  BuildContext context,
  Key providerKey,
) {
  return showAnchoredDialog(
    context: context,
    width: 420,
    builder: (_) => LibrarySavedFiltersDialogue(
      providerKey: providerKey,
      opener: context,
    ),
  );
}

class LibrarySavedFiltersDialogue extends ConsumerWidget {
  final Key providerKey;

  /// The page this was opened from, to go on from once this has closed.
  final BuildContext? opener;

  const LibrarySavedFiltersDialogue({
    super.key,
    required this.providerKey,
    this.opener,
  });

  void _leave(BuildContext context, void Function(BuildContext page) then) {
    final page = opener;
    Navigator.of(context).pop();
    if (page != null && page.mounted) then(page);
  }

  bool _isCurrentFilter(LibraryFilterModel filter, LibraryFilterModel currentFilters) {
    return filter == currentFilters;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = TextEditingController();
    final provider = ref.watch(librarySearchProvider(providerKey).notifier);

    final folderOverwrite = ref.watch(librarySearchProvider(providerKey).select((value) => value.folderOverwrite));
    final views = ref.watch(librarySearchProvider(providerKey).select((value) => value.views.included));

    final currentFilters = ref.watch(librarySearchProvider(providerKey).select((value) => value.filters));

    final filters = ref.watch(provider.filterProvider);
    final filterProvider = ref.watch(provider.filterProvider.notifier);

    final anyFilterSelected = filters.any(
      (element) => _isCurrentFilter(element.filter, currentFilters),
    );

    final activeLibraries = views.map((e) => e.name).join(", ");
    final folderNames = folderOverwrite.included.map((e) => e.name).join(", ");
    final libraryNames = folderNames.isNotEmpty ? folderNames : activeLibraries;

    List<ItemActionButton> filterActions(LibraryFiltersModel filter, bool isCurrentFilter) => [
          ItemActionButton(
            label: Text(context.localized.applyFilter),
            action: isCurrentFilter
                ? null
                : () {
                    provider.loadModel(filter);
                  },
            icon: const Icon(IconsaxPlusBold.filter_add),
          ),
          if (views.length == 1 || folderOverwrite.included.length == 1)
            ItemActionButton(
              label: Text(context.localized.defaultFilterForLibrary),
              backgroundColor: filter.isFavourite ? Colors.yellowAccent.shade700.withValues(alpha: 0.5) : null,
              foregroundColor: filter.isFavourite ? Colors.yellowAccent : null,
              action: () => provider.saveFilter(filter.copyWith(isFavourite: !filter.isFavourite)),
              icon: Icon(
                color: filter.isFavourite ? Colors.yellowAccent : null,
                filter.isFavourite ? IconsaxPlusBold.star_1 : IconsaxPlusLinear.star_1,
              ),
            ),
          ItemActionButton(
            label: Text(context.localized.showInSideBar),
            backgroundColor: filter.showInSideBar ? Colors.lightBlueAccent.shade700.withValues(alpha: 0.5) : null,
            foregroundColor: filter.showInSideBar ? Colors.lightBlueAccent : null,
            action: () => provider.saveFilter(filter.copyWith(showInSideBar: !filter.showInSideBar)),
            icon: Icon(
              color: filter.showInSideBar ? Colors.lightBlueAccent : null,
              filter.showInSideBar ? IconsaxPlusBold.menu : IconsaxPlusLinear.menu_1,
            ),
          ),
          ItemActionButton(
            label: Text(context.localized.updateFilterForLibrary),
            action: isCurrentFilter ? null : () => provider.updateFilter(filter),
            icon: const Icon(IconsaxPlusBold.refresh),
          ),
          if (folderOverwrite.isEmpty)
            ItemActionButton(
              label: Text(context.localized.labelFromFilter),
              action: () => _leave(
                context,
                (page) => makeLabelOfFilters(page, filters: filter.filter, shown: filter.ids, name: filter.name),
              ),
              icon: const Icon(IconsaxPlusLinear.tag),
            ),
          ItemActionButton(
            label: Text(context.localized.delete),
            action: () {
              showDefaultAlertDialog(
                context,
                context.localized.removeFilterForLibrary(filter.name),
                context.localized.deleteFilterConfirmation,
                (context) {
                  filterProvider.removeFilter(filter);
                  Navigator.of(context).pop();
                },
                context.localized.delete,
                (context) {
                  Navigator.of(context).pop();
                },
                context.localized.cancel,
              );
            },
            backgroundColor: Theme.of(context).colorScheme.errorContainer,
            foregroundColor: Theme.of(context).colorScheme.onErrorContainer,
            icon: const Icon(IconsaxPlusLinear.trash),
          ),
        ];

    final smallSize = AdaptiveLayout.viewSizeOf(context) <= ViewSize.phone;

    return LookDialog(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          spacing: 4,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              "${context.localized.filter(filters.length)} for $libraryNames",
              style: LookPanel.titleStyle(context),
            ),
            if (filters.isNotEmpty) ...[
              const Divider(),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ...filters.map(
                      (filter) {
                        final isCurrentFilter = _isCurrentFilter(filter.filter, currentFilters);
                        return Container(
                          key: ValueKey(filter.id),
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: Card(
                            color: isCurrentFilter
                                ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.75)
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Row(
                                spacing: 8,
                                children: [
                                  Expanded(
                                    child: _FilterNameField(
                                      name: filter.name,
                                      onSubmitted: (value) => provider.updateFilterName(
                                        filter.copyWith(name: value),
                                      ),
                                    ),
                                  ),
                                  if (smallSize)
                                    // The look's menu button, with a mark a remote sees.
                                    LookMenuButton(
                                      role: LookRole.plain,
                                      items: (_) => filterActions(filter, isCurrentFilter),
                                    )
                                  else
                                    ...filterActions(filter, isCurrentFilter).map((e) => e.toButton()),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const Divider(),
            ],
            if (!anyFilterSelected)
              StatefulBuilder(builder: (context, setState) {
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                      child: Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: OutlinedTextField(
                              controller: controller,
                              label: context.localized.name,
                              onChanged: (value) => setState(() {}),
                              onSubmitted: (value) => provider.saveFiltersNew(value),
                            ),
                          ),
                          LookButton(
                            role: LookRole.primary,
                            onTap: controller.text.isEmpty
                                ? null
                                : () {
                                    provider.saveFiltersNew(controller.text);
                                  },
                            icon: const Icon(IconsaxPlusLinear.save_2),
                            child: Text(context.localized.save),
                          )
                        ],
                      ),
                    ),
                  ),
                );
              }),
            if (opener != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (folderOverwrite.isEmpty)
                      LookButton(
                        role: LookRole.secondary,
                        icon: const Icon(IconsaxPlusLinear.add),
                        onTap: () => _leave(
                          context,
                          (page) => makeLabelOfFilters(
                            page,
                            filters: currentFilters,
                            shown: views.map((view) => view.id),
                          ),
                        ),
                        child: Text(
                          currentFilters.hasActiveFilters
                              ? context.localized.labelFromFilters
                              : context.localized.labelNewWithFilters,
                        ),
                      ),
                    LookButton(
                      role: LookRole.secondary,
                      icon: const Icon(IconsaxPlusLinear.tag),
                      onTap: () => _leave(context, (page) => page.router.push(const LabelsRoute())),
                      child: Text(context.localized.labelsMine),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A saved filter's name, editable. Its controller lives with the field: one
/// made in the list's build was a new controller on every rebuild, never
/// disposed, and it threw away what was being typed.
class _FilterNameField extends StatefulWidget {
  const _FilterNameField({required this.name, required this.onSubmitted});

  final String name;
  final ValueChanged<String> onSubmitted;

  @override
  State<_FilterNameField> createState() => _FilterNameFieldState();
}

class _FilterNameFieldState extends State<_FilterNameField> {
  late final TextEditingController _controller = TextEditingController(text: widget.name);

  @override
  void didUpdateWidget(_FilterNameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name && _controller.text != widget.name) _controller.text = widget.name;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => OutlinedTextField(controller: _controller, onSubmitted: widget.onSubmitted);
}
