import 'package:flutter/material.dart';

import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/services/app_foreground.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

/// Whether this television comes to the front for a film sent to it. The
/// switch is the system's permission, on its own page; nothing is kept here,
/// so there is nothing to sync either.
class ComeToFrontSetting extends StatefulWidget {
  const ComeToFrontSetting({super.key});

  @override
  State<ComeToFrontSetting> createState() => _ComeToFrontSettingState();
}

class _ComeToFrontSettingState extends State<ComeToFrontSetting> {
  bool _permitted = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from the system's page.
    _lifecycle = AppLifecycleListener(onResume: _read);
    _read();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final permitted = await AppForeground.permitted();
    if (mounted && permitted != _permitted) setState(() => _permitted = permitted);
  }

  Future<void> _open() async {
    final message = context.localized.comeToFrontNoPage;
    if (!await AppForeground.openPermission()) FladderSnack.show(message);
  }

  @override
  Widget build(BuildContext context) => SettingsListTile(
    label: Text(context.localized.comeToFrontTitle),
    subLabel: Text(context.localized.comeToFrontDesc),
    onTap: _open,
    trailing: LookStateMark(kind: LookMarkKind.toggle, value: _permitted),
  );
}
