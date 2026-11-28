import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/providers/control_panel/control_users_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

Future<void> openPasswordResetDialog(BuildContext context) {
  return showAdaptiveDialog(
    context: context,
    barrierDismissible: true,
    builder: (context) => const PasswordResetDialog(),
  );
}

class PasswordResetDialog extends ConsumerStatefulWidget {
  const PasswordResetDialog({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _PasswordResetDialogState();
}

class _PasswordResetDialogState extends ConsumerState<PasswordResetDialog> {
  final currentPasswordController = TextEditingController();
  final newPasswordController = TextEditingController();
  final confirmPasswordController = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final controlUserProvider = ref.read(controlUsersProvider.notifier);
    final currentUser = ref.watch(userProvider);
    final hasConfiguredPassword = currentUser?.hasConfiguredPassword ?? false;
    return LookDialog(
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            spacing: 16,
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(context.localized.resetPassword, style: LookPanel.titleStyle(context)),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    spacing: 6,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasConfiguredPassword)
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(child: Text(context.localized.currentPassword)),
                            Flexible(
                              child: OutlinedTextField(
                                controller: currentPasswordController,
                              ),
                            )
                          ],
                        ),
                      Row(
                        spacing: 8,
                        children: [
                          Expanded(child: Text(context.localized.newPassword)),
                          Flexible(
                            child: OutlinedTextField(
                              controller: newPasswordController,
                            ),
                          )
                        ],
                      ),
                      Row(
                        spacing: 8,
                        children: [
                          Expanded(child: Text(context.localized.confirmPassword)),
                          Flexible(
                            child: OutlinedTextField(
                              controller: confirmPasswordController,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                spacing: 12,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  LookDialogAction.cancel(
                    label: context.localized.cancel,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  LookDialogAction(
                    label: context.localized.savePassword,
                    onTap: () async {
                      if (newPasswordController.text != confirmPasswordController.text) {
                        FladderSnack.show(
                          context.localized.passwordMismatch,
                          context: context,
                        );
                        return;
                      }
                      final responseMessage = await controlUserProvider.setUserPassword(
                        ref.read(userProvider)?.id,
                        current: currentPasswordController.text,
                        newPassword: newPasswordController.text,
                        confirmPassword: confirmPasswordController.text,
                      );
                      if (responseMessage == null) {
                        FladderSnack.show(
                          context.localized.passwordChangeSuccess,
                          context: context,
                        );
                        Navigator.of(context).pop();
                      } else {
                        FladderSnack.show(
                          responseMessage,
                          context: context,
                        );
                      }
                    },
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}
