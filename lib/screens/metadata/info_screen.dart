import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/information_model.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/items/information_provider.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/clipboard_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/clickable_text.dart';
import 'package:chudder/widgets/shared/fade_and_drop.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
Future<void> showInfoScreen(BuildContext context, ItemBaseModel item) async {
  return showDialogAdaptive(
    context: context,
    // As wide as its lines read well, not the whole television.
    builder: (context) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 960),
      child: ItemInfoScreen(
        item: item,
      ),
    ),
  );
}

class ItemInfoScreen extends ConsumerStatefulWidget {
  final ItemBaseModel item;
  const ItemInfoScreen({required this.item, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => ItemInfoScreenState();
}

class ItemInfoScreenState extends ConsumerState<ItemInfoScreen> {
  StateNotifierProvider<InformationNotifier, InformationProviderModel> get provider =>
      informationProvider(widget.item.id);

  FocusNode focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      focusNode.requestFocus();
      return ref.read(provider.notifier).getItemInformation(widget.item);
    });
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(provider);
    final videoStreams = (info.model?.videoStreams.map((map) => streamModel("Video", map)) ?? []).toList();
    final audioStreams = (info.model?.audioStreams.map((map) => streamModel("Audio", map)) ?? []).toList();
    final subStreams = (info.model?.subStreams.map((map) => streamModel("Subtitle", map)) ?? []).toList();
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Focus(
        autofocus: true,
        focusNode: focusNode,
        onKeyEvent: (node, event) => KeyEventResult.ignored,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.max,
                  spacing: 12,
                  children: [
                    Expanded(
                      child: Text(
                        widget.item.name,
                        softWrap: false,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: LookPanel.titleStyle(context),
                      ),
                    ),
                    LookIconButton(
                      tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                      onTap: () => context.copyToClipboard(info.model.toString()),
                      icon: const Icon(Icons.copy_all_rounded),
                    ),
                    LookIconButton(
                      tooltip: context.localized.refresh,
                      onTap: () => ref.read(provider.notifier).getItemInformation(widget.item),
                      icon: const Icon(IconsaxPlusLinear.refresh),
                    ),
                  ],
                ),
                const Opacity(opacity: 0.3, child: Divider()),
              ],
            ),
            const SizedBox(height: 6),
            Flexible(
              fit: FlexFit.loose,
              child: ListView(
                shrinkWrap: true,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      if (info.model != null) ...{
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: double.infinity, child: streamModel("Info", info.model!.baseInformation)),
                            if ([...videoStreams, ...audioStreams, ...subStreams].isNotEmpty) ...{
                              const Divider(),
                              Wrap(
                                alignment: WrapAlignment.start,
                                runAlignment: WrapAlignment.start,
                                crossAxisAlignment: WrapCrossAlignment.start,
                                runSpacing: 16,
                                spacing: 16,
                                children: [
                                  ...videoStreams,
                                  ...audioStreams,
                                  ...subStreams,
                                ],
                              ),
                            },
                          ],
                        ),
                      },
                      // Its room stays when it is gone, so the dialog keeps
                      // its size; the spinner itself does not go on turning
                      // unseen.
                      Center(
                        child: SizedBox.square(
                          dimension: 32,
                          child: FadeAndDrop(
                            visible: info.loading,
                            duration: const Duration(milliseconds: 250),
                            child: const LookSpinner(),
                          ),
                        ),
                      )
                    ],
                  ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                LookDialogAction.cancel(
                  label: context.localized.close,
                  onTap: () => Navigator.of(context).pop(),
                )
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget tileRow(String title, String value) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Flexible(
          child: ClickableText(
            text: title,
            onTap: () => context.copyToClipboard(value),
            style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
        ),
        Text(
          ":  ",
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
        ),
        Flexible(
          flex: 3,
          child: SelectableText(
            value,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ],
    );
  }

  Card streamModel(String title, Map<String, dynamic> map) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: ClickableText(
                    text: title,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                LookIconButton(
                  tooltip: MaterialLocalizations.of(context).copyButtonLabel,
                  onTap: () => context.copyToClipboard(InformationModel.mapToString(map)),
                  icon: const Icon(Icons.copy_all_rounded),
                )
              ],
            ),
            const SizedBox(height: 6),
            ...map.entries
                .where((element) => element.value != null)
                .map((mapEntry) => tileRow(mapEntry.key, mapEntry.value.toString()))
          ],
        ),
      ),
    );
  }
}
