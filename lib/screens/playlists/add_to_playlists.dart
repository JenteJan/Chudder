import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/playlist_model.dart';
import 'package:chudder/providers/playlist_provider.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
Future<void> addItemToPlaylist(BuildContext context, List<ItemBaseModel> item) {
  return showDialogAdaptive(
    context: context,
    // A list of names: as wide as a name needs, not the whole television.
    builder: (context) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: AddToPlaylist(items: item),
    ),
  );
}

class AddToPlaylist extends ConsumerStatefulWidget {
  final List<ItemBaseModel> items;
  const AddToPlaylist({required this.items, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _AddToPlaylistState();
}

class _AddToPlaylistState extends ConsumerState<AddToPlaylist> {
  final TextEditingController controller = TextEditingController();
  late final provider = playlistProvider;

  @override
  void initState() {
    super.initState();
    Future.microtask(() => ref.read(provider.notifier).setItems(widget.items));
  }

  /// Puts the item in [playlist], or takes it out when it is in it.
  Future<void> _toggle(PlaylistModel playlist, bool containsItem) async {
    final notifier = ref.read(provider.notifier);
    final response =
        containsItem ? await notifier.removeFromPlaylist(playlist: playlist) : await notifier.addToPlaylist(playlist: playlist);
    if (!context.mounted) return;
    FladderSnack.show(
        response.isSuccessful
            ? (containsItem
                ? context.localized.removedFromPlaylist(playlist.name)
                : context.localized.addedToPlaylist(playlist.name))
            : '${context.localized.somethingWentWrong} - (${response.statusCode}) - ${response.base.reasonPhrase}',
        context: context);
  }

  @override
  Widget build(BuildContext context) {
    final playListProvider = ref.watch(provider);
    return ActionContent(
      title: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.items.length == 1
                      ? context.localized.addToPlaylist
                      : context.localized.addItemsToPlaylist(widget.items.length),
                  // Every panel's title, as the collection dialog beside it.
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
                    label: context.localized.addToNewPlaylist,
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
                          final response = await ref.read(provider.notifier).addToNewPlaylist(name: name);
                          if (context.mounted) {
                            FladderSnack.show(
                                response.isSuccessful
                                    ? context.localized.addedToPlaylist(name)
                                    : '${context.localized.somethingWentWrong} - (${response.statusCode}) - ${response.base.reasonPhrase}',
                                context: context);
                          }
                          setState(() => controller.text = '');
                        }
                      : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ),
          if (playListProvider.isLoading && playListProvider.collections.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: LookSpinner()),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                ...playListProvider.collections.entries.map(
                  // The look's choice row: a tick on the ones it is in, the
                  // look's selected fill, one stop for the pad and pointer.
                  (e) => LookChoiceRow(
                    title: e.key.name,
                    mark: LookChoiceMark.check,
                    selected: e.value == true,
                    autofocus: false,
                    onTap: () => _toggle(e.key, e.value == true),
                    trailing: e.value == null && playListProvider.isLoading
                        ? const SizedBox.square(
                            dimension: 18,
                            child: LookSpinner(),
                          )
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        LookDialogAction(
          label: context.localized.close,
          onTap: () => Navigator.of(context).pop(),
        )
      ],
    );
  }
}
