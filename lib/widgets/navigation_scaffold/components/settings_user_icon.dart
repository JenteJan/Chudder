import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/providers/update_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/home_screen.dart';
import 'package:chudder/screens/shared/flat_button.dart';
import 'package:chudder/screens/shared/user_icon.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/theme_extensions.dart';

class SettingsUserIcon extends ConsumerWidget {
  const SettingsUserIcon({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = 24.0;
    final user = ref.watch(userProvider);
    final hasNewUpdate = ref.watch(hasNewUpdateProvider);
    // A circle in every look, as the chrome buttons beside it are - and its
    // focus mark the same shape. Classic's small corner made a square avatar
    // next to round SyncPlay and Cast.
    const corner = 999.0;
    return Tooltip(
      message: context.localized.settings,
      waitDuration: const Duration(seconds: 1),
      child: FlatButton(
        borderRadiusGeometry: BorderRadius.circular(corner),
        onLongPress: () => context.router.push(const LockRoute()),
        onTap: () => showHomeTab(context.router.root, HomeTabs.settings),
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            UserIcon(
              user: user,
              cornerRadius: corner,
            ),
            if (hasNewUpdate)
              Transform.translate(
                offset: Offset(size / 4, size / 4),
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    color: context.colors.surface,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: FittedBox(
                      child: Icon(
                        IconsaxPlusBold.information,
                        color: context.colors.primary,
                      ),
                    ),
                  ),
                ),
              )
          ],
        ),
      ),
    );
  }
}
