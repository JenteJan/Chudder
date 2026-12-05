import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/screens/settings/widgets/settings_message_box.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<String?> showAdvancedLoginOptionsDialog(BuildContext context, {String? initialSeerrUrl}) async {
  return await showTvDialog<String>(
    context: context,
    builder: (context) => _AdvancedLoginOptionsDialog(initialSeerrUrl: initialSeerrUrl),
  );
}

class _AdvancedLoginOptionsDialog extends ConsumerStatefulWidget {
  final String? initialSeerrUrl;

  const _AdvancedLoginOptionsDialog({this.initialSeerrUrl});

  @override
  ConsumerState<_AdvancedLoginOptionsDialog> createState() => _AdvancedLoginOptionsDialogState();
}

class _AdvancedLoginOptionsDialogState extends ConsumerState<_AdvancedLoginOptionsDialog> {
  late final TextEditingController seerrUrlController = TextEditingController(text: widget.initialSeerrUrl ?? '');
  bool _probing = false;
  String? _warning;

  @override
  void dispose() {
    seerrUrlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LookAlertDialog(
      title: Row(
        children: [
          const Icon(IconsaxPlusLinear.setting_3),
          const SizedBox(width: 12),
          Text(context.localized.advanced),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            if (_warning != null) SettingsMessageBox(_warning!, messageType: MessageType.warning),
            OutlinedTextField(
              controller: seerrUrlController,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              autoFillHints: const [AutofillHints.url],
              autocorrect: false,
              label: context.localized.seerrServer,
              onSubmitted: (_) => _save(),
            ),
          ],
        ),
      ),
      actions: [
        LookDialogAction.cancel(
          autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
          label: context.localized.cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
        // Shows its own spinner while the address is checked, and stays
        // pressable (doing nothing) so the remote keeps its place on it.
        LookDialogAction(
          label: context.localized.save,
          onTap: _save,
        ),
      ],
    );
  }

  Future<void> _save() async {
    if (_probing) return;
    final url = seerrUrlController.text.trim();
    if (url.isEmpty) {
      Navigator.of(context).pop(url);
      return;
    }
    setState(() {
      _probing = true;
      _warning = null;
    });
    try {
      final result = await probeAndNormalizeUrl(url, probeSeerrUrl);
      if (!mounted) return;
      if (result.probed) {
        Navigator.of(context).pop(result.url);
      } else {
        seerrUrlController.text = result.url;
        _warning = context.localized.seerrUrlSchemeWarning;
      }
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }
}
