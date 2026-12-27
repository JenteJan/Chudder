import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/enum_models.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<void> showRefreshPopup(BuildContext context, String itemId, String itemName) async {
  return showTvDialog(
    context: context,
    builder: (context) => RefreshPopupDialog(
      itemId: itemId,
      name: itemName,
    ),
  );
}

class RefreshPopupDialog extends ConsumerStatefulWidget {
  final String itemId;
  final String name;

  const RefreshPopupDialog({required this.itemId, required this.name, super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _RefreshPopupDialogState();
}

class _RefreshPopupDialogState extends ConsumerState<RefreshPopupDialog> {
  MetadataRefresh refreshMode = MetadataRefresh.defaultRefresh;
  bool replaceAllMetadata = false;
  bool replaceTrickplayImages = false;

  @override
  Widget build(BuildContext context) {
    return LookDialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: AdaptiveLayout.inputDeviceOf(context) == InputDevice.pointer ? 700 : double.infinity),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      context.localized.refreshPopup(widget.name),
                      style: LookPanel.titleStyle(context),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: EnumBox(
                current: refreshMode.label(context),
                autoFocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
                itemBuilder: (context) => MetadataRefresh.values
                    .map((value) => ItemActionButton(
                          label: Text(value.label(context)),
                          action: () => setState(() {
                            refreshMode = value;
                          }),
                        ))
                    .toList(),
              ),
            ),
            if (refreshMode != MetadataRefresh.defaultRefresh) ...[
              SettingsListTile(
                label: Text(context.localized.replaceExistingImages),
                onTap: () => setState(() => replaceAllMetadata = !replaceAllMetadata),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: replaceAllMetadata),
              ),
              SettingsListTile(
                label: Text(context.localized.regenerateTrickplayImages),
                onTap: () => setState(() => replaceTrickplayImages = !replaceTrickplayImages),
                trailing: LookStateMark(kind: LookMarkKind.toggle, value: replaceTrickplayImages),
              ),
            ],
            SettingsListTile(
              label: Text(
                context.localized.refreshPopupContentMetadata,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                spacing: 8,
                children: [
                  LookDialogAction.cancel(
                    label: context.localized.cancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  LookDialogAction(
                    label: context.localized.refresh,
                    onTap: () async {
                      await FladderSnack.showResponse(
                        ref.read(userProvider.notifier).refreshMetaData(
                              widget.itemId,
                              metadataRefreshMode: refreshMode,
                              replaceAllMetadata: replaceAllMetadata,
                              replaceTrickplayImages: replaceTrickplayImages,
                            ),
                        successTitle: context.localized.scanningName(widget.name),
                      );

                      if (context.mounted) Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
            )
          ],
        ),
      ),
    );
  }
}
