import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/providers/shared_provider.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

class LoginEditUser extends ConsumerWidget {
  final AccountModel user;
  final ValueChanged<String>? onTapServer;
  const LoginEditUser({required this.user, this.onTapServer, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LookAlertDialog(
      title: Center(child: Text(user.name)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          if (user.credentials.serverName.isNotEmpty)
            Row(
              children: [
                const Icon(Icons.dns_rounded),
                const SizedBox(width: 8),
                Text(user.credentials.serverName),
              ],
            ),
          if (user.credentials.url.isNotEmpty)
            Row(
              children: [
                const Icon(Icons.http_rounded),
                const SizedBox(width: 8),
                Text(user.credentials.url),
                if (onTapServer != null) ...{
                  const SizedBox(width: 8),
                  LookButton(
                    role: LookRole.secondary,
                    width: 40,
                    padding: EdgeInsets.zero,
                    onTap: () {
                      onTapServer?.call(user.credentials.url);
                    },
                    child: const Icon(Icons.send_rounded, size: 20),
                  )
                }
              ],
            ),
          Row(
            children: [
              Icon(user.authMethod.icon),
              const SizedBox(width: 8),
              Text(user.authMethod.name(context)),
            ],
          ),
          Row(
            children: [
              const Icon(IconsaxPlusBold.clock),
              const SizedBox(width: 8),
              Column(
                mainAxisAlignment: MainAxisAlignment.start,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat.yMMMEd(context.localized.localeName).format(user.lastUsed)),
                  Text(DateFormat.Hms(context.localized.localeName).format(user.lastUsed)),
                ],
              ),
            ],
          ),
          const Divider(),
          Tooltip(
            message: context.localized.removeUserDesc,
            waitDuration: const Duration(milliseconds: 500),
            child: SizedBox(
              height: 50,
              // The look's danger button: it was the one red-on-white button
              // with literal colours, and lost them under the remote's ring.
              child: LookButton(
                role: LookRole.danger,
                height: null,
                onTap: () async {
                  await ref.read(sharedUtilityProvider).removeAccount(user);
                  ref.read(authProvider.notifier).getSavedAccounts();
                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 8,
                  children: [
                    const Icon(Icons.remove_rounded),
                    Text(context.localized.removeUser),
                  ],
                ),
              ),
            ),
          ),
        ].addPadding(const EdgeInsets.symmetric(vertical: 8)),
      ),
    );
  }
}
