import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme.dart';
import 'package:chudder/util/focus_provider.dart';

enum MessageType {
  info,
  warning,
  error;

  Color color(BuildContext context) => switch (this) {
        MessageType.info => Theme.of(context).colorScheme.secondaryContainer,
        MessageType.warning => Theme.of(context).colorScheme.primaryContainer,
        MessageType.error => Theme.of(context).colorScheme.errorContainer,
      };
}

class SettingsMessageBox extends ConsumerWidget {
  final String message;
  final MessageType messageType;
  final VoidCallback? onTap;
  const SettingsMessageBox(this.message, {this.messageType = MessageType.info, this.onTap, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8).add(
          EdgeInsets.symmetric(
            horizontal: MediaQuery.paddingOf(context).horizontal,
          ),
        ),
        child: Card(
          elevation: 2,
          color: messageType.color(context),
          // The card's own button when it does something: the remote's ring
          // in the card's corners, where the bare ink well showed nothing.
          child: FocusButton(
            onTap: onTap,
            borderRadius: FladderTheme.smallShape.borderRadius,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    switch (messageType) {
                      MessageType.info => IconsaxPlusLinear.information,
                      MessageType.warning => IconsaxPlusLinear.warning_2,
                      MessageType.error => IconsaxPlusLinear.danger,
                    },
                  ),
                  Flexible(
                    child: Text(message),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
