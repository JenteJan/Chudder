import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/services/default_player.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

/// The settings row that helps make Chudder the app that opens video files,
/// in whatever way the device allows (see [DefaultPlayerWay]). Nothing where
/// it allows none.
class DefaultPlayerSetting extends StatelessWidget {
  const DefaultPlayerSetting({super.key});

  @override
  Widget build(BuildContext context) {
    final way = DefaultPlayer.way;
    if (way == null) return const SizedBox.shrink();
    return SettingsListTile(
      label: Text(context.localized.defaultPlayerTitle),
      subLabel: Text(context.localized.defaultPlayerDesc),
      onTap: () => showTvDialog(
        context: context,
        builder: (_) => DefaultPlayerDialog(way: way),
      ),
    );
  }
}

/// What the device allows, with the steps for the rest.
class DefaultPlayerDialog extends ConsumerStatefulWidget {
  const DefaultPlayerDialog({required this.way, super.key});

  final DefaultPlayerWay way;

  @override
  ConsumerState<DefaultPlayerDialog> createState() => _DefaultPlayerDialogState();
}

class _DefaultPlayerDialogState extends ConsumerState<DefaultPlayerDialog> {
  DefaultPlayerStatus? _status;

  DefaultPlayer get _host => ref.read(defaultPlayerProvider);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final status = await _host.status();
    if (mounted) setState(() => _status = status);
  }

  /// Runs [action], says so when it fails, and reads the status again.
  Future<void> _run(Future<bool> Function() action, {String? done}) async {
    final ok = await action();
    if (!mounted) return;
    if (!ok) {
      FladderSnack.show(context.localized.defaultPlayerFailed, context: context);
    } else if (done != null) {
      FladderSnack.show(done, context: context);
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final l10n = context.localized;
    final (String text, List<Widget> actions) = switch (widget.way) {
      DefaultPlayerWay.systemSettings => (
        status != null && !status.listed ? l10n.defaultPlayerWindowsNotListed : l10n.defaultPlayerWindowsSteps,
        [
          if (status?.canUnlist == true)
            LookDialogAction.secondary(label: l10n.defaultPlayerWindowsUnlist, onTap: () => _run(_host.unlist)),
          if (status != null && !status.listed && status.canList)
            LookDialogAction(
              autofocus: true,
              label: l10n.defaultPlayerWindowsList,
              // Listed, the user picks it on the page that follows.
              onTap: () => _run(() async => await _host.list() && await _host.openSystemSettings()),
            )
          else
            LookDialogAction(
              autofocus: true,
              label: l10n.defaultPlayerOpenSettings,
              onTap: () => _run(_host.openSystemSettings),
            ),
        ],
      ),
      DefaultPlayerWay.setDirectly => (
        status?.isDefault == true ? l10n.defaultPlayerMacIsDefault : l10n.defaultPlayerMacSteps,
        [
          if (status?.isDefault != true)
            LookDialogAction(
              autofocus: true,
              label: l10n.defaultPlayerMake,
              onTap: () => _run(_host.makeDefault, done: l10n.defaultPlayerDone),
            ),
        ],
      ),
      DefaultPlayerWay.chooser => (
        l10n.defaultPlayerAndroidSteps,
        [
          LookDialogAction(
            autofocus: true,
            label: l10n.defaultPlayerOpenSettings,
            onTap: () => _run(_host.openSystemSettings),
          ),
        ],
      ),
    };
    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.video_play),
      title: Text(l10n.defaultPlayerTitle),
      scrollable: true,
      content: Text(text),
      actions: [
        LookDialogAction.cancel(label: l10n.close, onTap: () => Navigator.of(context).pop()),
        ...actions,
      ],
    );
  }
}
