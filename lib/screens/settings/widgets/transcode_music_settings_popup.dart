import 'package:flutter/material.dart';

import 'package:chudder/models/syncing/transcode_music_download_model.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/bitrate_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/anchored_surface.dart';

Future<void> showTranscodeMusicSettingsPopup({
  required BuildContext context,
  required TranscodeMusicDownloadModel current,
  required Function(TranscodeMusicDownloadModel value) onChanged,
  Function? onClosed,

  /// Offers an "always use these settings" box. The download flow ticks it to
  /// stop being asked; the settings screen has no use for it.
  bool showAlwaysOption = false,
  Function(bool always)? onAlways,
}) async {
  await showAnchoredDialog(
    context: context,
    width: 400,
    builder: (context) {
      return LookDialog(
        child: Padding(
          padding: const EdgeInsets.all(8.0),
          child: TranscodeMusicSettingsPopup(
            current: current,
            onChanged: onChanged,
            onClosed: onClosed,
            showAlwaysOption: showAlwaysOption,
            onAlways: onAlways,
          ),
        ),
      );
    },
  );
}

class TranscodeMusicSettingsPopup extends StatefulWidget {
  final TranscodeMusicDownloadModel current;
  final Function(TranscodeMusicDownloadModel value) onChanged;
  final Function? onClosed;
  final bool showAlwaysOption;
  final Function(bool always)? onAlways;
  const TranscodeMusicSettingsPopup({
    required this.current,
    required this.onChanged,
    this.onClosed,
    this.showAlwaysOption = false,
    this.onAlways,
    super.key,
  });

  @override
  State<TranscodeMusicSettingsPopup> createState() => _TranscodeMusicSettingsPopupState();
}

class _TranscodeMusicSettingsPopupState extends State<TranscodeMusicSettingsPopup> {
  late TranscodeMusicDownloadModel currentModel = widget.current;
  bool alwaysUseThese = false;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 400),
      child: Column(
        spacing: 16,
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.localized.transcodeInfoTitle, style: LookPanel.titleStyle(context)),
          ),
          SingleChildScrollView(
            child: Column(
              children: [
                // The row is the control; the switch is its picture.
                SettingsListTile(
                  label: Text(context.localized.enabled),
                  onTap: () => setState(() => currentModel = currentModel.copyWith(enabled: !currentModel.enabled)),
                  trailing: LookStateMark(kind: LookMarkKind.toggle, value: currentModel.enabled),
                ),
                SettingsListTileEnum(
                  label: Text(context.localized.bitrateLabel),
                  current: currentModel.maxBitrate.label(context),
                  itemBuilder: (context) {
                    return Bitrate.values
                        .where((element) => element != Bitrate.auto)
                        .map((e) => ItemActionButton(
                              label: Text(e.label(context)),
                              action: () {
                                setState(() {
                                  currentModel = currentModel.copyWith(maxBitrate: e);
                                });
                              },
                            ))
                        .toList();
                  },
                ),
                SettingsListTileEnum(
                  label: Text(context.localized.audioCodecLabel),
                  current: currentModel.audioCodec.label,
                  itemBuilder: (context) {
                    return MusicAudioCodec.values
                        .map((e) => ItemActionButton(
                              label: Text(e.label),
                              action: () {
                                setState(() {
                                  currentModel = currentModel.copyWith(audioCodec: e);
                                });
                              },
                            ))
                        .toList();
                  },
                ),
                SettingsListTileEnum(
                  label: Text(context.localized.containerLabel),
                  current: currentModel.container.label,
                  itemBuilder: (context) {
                    return MusicContainer.values
                        .map((e) => ItemActionButton(
                              label: Text(e.label),
                              action: () {
                                setState(() {
                                  currentModel = currentModel.copyWith(container: e);
                                });
                              },
                            ))
                        .toList();
                  },
                ),
              ],
            ),
          ),
          if (widget.showAlwaysOption)
            LookTile.checkbox(
              value: alwaysUseThese,
              markLeading: true,
              title: Text(context.localized.downloadQualityAlways),
              subtitle: Text(context.localized.downloadQualityAlwaysDesc),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              onTap: () {
                final value = !alwaysUseThese;
                setState(() => alwaysUseThese = value);
              },
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              LookDialogAction.cancel(
                label: context.localized.cancel,
                onTap: () {
                  if (widget.onClosed != null) {
                    widget.onClosed!();
                  }
                  Navigator.of(context).pop();
                },
              ),
              const SizedBox(width: 8),
              LookDialogAction(
                label: context.localized.set,
                onTap: () {
                  widget.onChanged(currentModel);
                  widget.onAlways?.call(alwaysUseThese);
                  Navigator.of(context).pop();
                },
              ),
            ],
          )
        ],
      ),
    );
  }
}
