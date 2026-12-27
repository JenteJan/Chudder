import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/boxset_model.dart';
import 'package:chudder/models/api_result.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/collections_provider.dart';
import 'package:chudder/screens/collections/open_containing_collection.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
Future<void> addItemToCollection(BuildContext context, List<ItemBaseModel> item) {
  // A sheet on a phone, like every other thing an item's menu opens there;
  // it used to take over the whole screen.
  if (AdaptiveLayout.viewSizeOf(context) < ViewSize.tablet) {
    // The sheet keeps itself above the keyboard (for the name of a new
    // collection) and to 85% of the screen.
    return showLookModalBottomSheet(
      context: context,
      // The sheet's own header carries the title and the refresh.
      builder: (sheetContext) => LookSheet(
        title: item.length == 1
            ? sheetContext.localized.addToCollection
            : sheetContext.localized.addItemsToCollection(item.length),
        actions: [
          Consumer(
            builder: (context, ref, _) => LookIconButton(
              tooltip: context.localized.refresh,
              onTap: () => ref.read(collectionsProvider.notifier).setItems(item, refresh: true),
              icon: const Icon(IconsaxPlusLinear.refresh),
            ),
          ),
        ],
        child: AddToCollection(items: item, showClose: false, opener: context),
      ),
    );
  }
  return showDialogAdaptive(
    context: context,
    // A list of names: as wide as a name needs, not the whole television.
    builder: (dialogContext) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: AddToCollection(
        items: item,
        opener: context,
      ),
    ),
  );
}

class AddToCollection extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;

  /// The close button at the foot; a sheet is dragged or tapped away instead.
  final bool showClose;

  /// What opened this, to open a collection's page from.
  final BuildContext? opener;
  const AddToCollection({required this.items, this.showClose = true, this.opener, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _AddToCollectionState();
}

class _AddToCollectionState extends ConsumerState<AddToCollection> {
  final TextEditingController controller = TextEditingController();
  late final provider = collectionsProvider;

  /// The collections the item was in when the list found out, by id. They go
  /// first - and stay where they are when ticked or unticked afterwards, so a
  /// row does not jump away from under the finger that pressed it.
  final Set<String> _alreadyIn = {};
  final Set<String> _known = {};

  List<MapEntry<BoxSetModel, bool?>> _ordered(Map<BoxSetModel, bool?> collections) {
    for (final entry in collections.entries) {
      if (entry.value == null || !_known.add(entry.key.id)) continue;
      if (entry.value == true) _alreadyIn.add(entry.key.id);
    }
    return [
      ...collections.entries.where((entry) => _alreadyIn.contains(entry.key.id)),
      ...collections.entries.where((entry) => !_alreadyIn.contains(entry.key.id)),
    ];
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(provider.notifier).setItems(widget.items));
  }

  @override
  Widget build(BuildContext context) {
    final collectionProvider = ref.watch(provider);
    return ActionContent(
      title: !widget.showClose && widget.items.length != 1
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // In a sheet the sheet's header has the title and the refresh.
                if (widget.showClose)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.items.length == 1
                              ? context.localized.addToCollection
                              : context.localized.addItemsToCollection(widget.items.length),
                          style: LookPanel.titleStyle(context),
                        ),
                      ),
                      LookIconButton(
                        tooltip: context.localized.refresh,
                        onTap: () => ref.read(provider.notifier).setItems(widget.items, refresh: true),
                        icon: const Icon(IconsaxPlusLinear.refresh),
                      ),
                    ],
                  ),
                if (widget.items.length == 1) ItemBottomSheetPreview(item: widget.items.first),
              ],
            ),
      child: Column(
        // As tall as the rows, not the room the dialog may take.
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // In line with the rows under it, which keep room for the
          // look's focus mark.
          Padding(
            padding: LookRowMetrics.inset,
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: OutlinedTextField(
                    label: context.localized.addToNewCollection,
                    controller: controller,
                    onChanged: (value) => setState(() {}),
                  ),
                ),
                LookIconButton(
                  role: LookRole.secondary,
                  tooltip: context.localized.add,
                  onTap: controller.text.isNotEmpty
                      ? () async {
                          final name = controller.text;
                          final response = await ref.read(provider.notifier).addToNewCollection(name: name);
                          if (!context.mounted) return;
                          FladderSnack.show(
                              response.isSuccessful
                                  ? context.localized.addedToCollection(name)
                                  : response.refusal(context.localized),
                              context: context);
                          if (response.isSuccessful) setState(() => controller.text = '');
                        }
                      : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
          if (collectionProvider.isLoading && collectionProvider.collections.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: LookSpinner()),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                ..._ordered(collectionProvider.collections).map(
                  (e) => LookChoiceRow(
                    // The look's choice row: a tick on the ones it is in, the
                    // look's selected fill, one stop for the pad and pointer.
                    title: e.key.name,
                    mark: LookChoiceMark.check,
                    selected: e.value == true,
                    autofocus: false,
                    onTap: () => toggleCollection(e.key, e.value == true),
                    trailing: e.value == null && collectionProvider.isLoading
                        ? const SizedBox.square(
                            dimension: 18,
                            child: LookSpinner(),
                          )
                        : null,
                    // Beside the row, not in it, so a remote reaches it with
                    // right; only for one it is in. The others keep its room,
                    // so every row ends in one line.
                    menu: e.value == true
                        ? LookIconButton(
                            tooltip: context.localized.goToCollection,
                            onTap: () => _open(e.key),
                            size: 44,
                            iconSize: 22,
                            icon: const Icon(IconsaxPlusLinear.export_3),
                          )
                        : const SizedBox(width: 44),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        if (widget.showClose)
          LookDialogAction(
            label: context.localized.close,
            onTap: () => Navigator.of(context).pop(),
          ),
      ],
    );
  }

  /// Closes this and opens [boxSet]'s page, from the page this was opened
  /// over when it is still there.
  void _open(BoxSetModel boxSet) {
    final opener = widget.opener;
    Navigator.of(context).pop();
    openCollection(opener != null && opener.mounted ? opener : context, boxSet.id);
  }

  Future<void> toggleCollection(BoxSetModel boxSet, bool value) async {
    if (value == true) {
      final response = await ref.read(provider.notifier).addToCollection(boxSet: boxSet, add: false);
      if (context.mounted) {
        FladderSnack.show(
            response.isSuccessful
                ? context.localized.removedFromCollection(boxSet.name)
                : response.refusal(context.localized),
            context: context);
      }
    } else {
      final response = await ref.read(provider.notifier).addToCollection(boxSet: boxSet, add: true);
      if (context.mounted) {
        FladderSnack.show(
            response.isSuccessful
                ? context.localized.addedToCollection(boxSet.name)
                : response.refusal(context.localized),
            context: context);
      }
    }
  }
}
