import 'package:flutter/material.dart';

import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/deep_link_helper.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<void> showConnectLinkDialog(
  BuildContext context,
  Function(AuthLinkData link) initLink,
) {
  return showTvDialog(
    context: context,
    builder: (context) {
      final textController = TextEditingController();
      void connect() {
        final link = textController.text;
        final data = AuthLinkData.parse(link);
        if (data != null) {
          initLink(data);
        } else {
          FladderSnack.show(context.localized.invalidAuthLink);
        }
        Navigator.of(context).pop();
      }

      // The look's dialog and buttons: close beside connect, where the
      // remote finds it, rather than a lone icon in the title.
      return LookAlertDialog(
        title: Text(context.localized.connectWithAuthLink),
        scrollable: true,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            spacing: 8,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A label above the field and a short hint in it: the whole
              // example link as the hint was cut off inside an empty field.
              OutlinedTextField(
                controller: textController,
                label: context.localized.loginLinkLabel,
                placeHolder: context.localized.loginLinkHint,
                showPlaceHolderUnfocused: true,
              ),
              Text(
                context.localized.authLinkDesc,
                style: const TextStyle(fontWeight: FontWeight.w400),
              ),
            ],
          ),
        ),
        actions: [
          LookDialogAction.cancel(
            label: context.localized.close,
            onTap: () => Navigator.of(context).pop(),
          ),
          LookDialogAction(
            label: context.localized.connect,
            onTap: connect,
          ),
        ],
      );
    },
  );
}
