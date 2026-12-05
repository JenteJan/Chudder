import 'package:flutter/material.dart';

import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/passcode_input.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/auth_service.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

Future<void> showAuthOptionsDialogue(
  BuildContext context,
  AccountModel currentUser,
  Function(AccountModel) setMethod,
) async {
  final availableOptions = await Authentication.available();
  if (!context.mounted) return;
  // The remote starts on the current method; a mouse or a finger starts on
  // nothing, or the tile wore a focus mark nobody put there.
  final dpad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
  final pageContext = context;
  showTvDialog(
    context: context,
    builder: (context) => LookAlertDialog(
      scrollable: true,
      icon: const Icon(IconsaxPlusBold.lock_1),
      title: Text(context.localized.appLockTitle(currentUser.name)),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: availableOptions
            .map(
              (method) => LookTile(
                selected: method == currentUser.authMethod,
                autofocus: dpad && method == currentUser.authMethod,
                leading: Icon(method.icon),
                title: Text(method.name(context)),
                onTap: () async {
                  switch (method) {
                    case Authentication.autoLogin:
                      setMethod.call(currentUser.copyWith(authMethod: method));
                      break;
                    case Authentication.biometrics:
                      final authenticated = await AuthService.authenticateUser(
                        context,
                        currentUser,
                        sensitiveTransaction: true,
                      );
                      if (authenticated) {
                        setMethod.call(currentUser.copyWith(authMethod: method));
                      } else if (context.mounted) {
                        FladderSnack.show(context.localized.biometricsFailedCheckAgain, context: context);
                      }
                      break;
                    case Authentication.passcode:
                      if (context.mounted) {
                        Navigator.of(context).pop();
                        // From the page: the dialog's own context goes with it.
                        Future.microtask(() {
                          if (!pageContext.mounted) return;
                          showPassCodeDialog(pageContext, (newPin) {
                            setMethod.call(currentUser.copyWith(authMethod: method, localPin: newPin));
                          });
                        });
                      }
                      return;
                    case Authentication.none:
                      setMethod.call(currentUser.copyWith(authMethod: method));
                      break;
                  }
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
              ),
            )
            .toList()
            .addPadding(const EdgeInsets.symmetric(vertical: 2)),
      ),
    ),
  );
}
