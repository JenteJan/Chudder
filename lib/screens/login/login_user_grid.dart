import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/providers/auth_provider.dart';
import 'package:chudder/screens/shared/user_icon.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/widgets/shared/look_button.dart';

class LoginUserGrid extends ConsumerWidget {
  final List<AccountModel> users;
  final bool editMode;
  final ValueChanged<AccountModel>? onPressed;
  final ValueChanged<AccountModel>? onLongPress;
  const LoginUserGrid({
    this.users = const [],
    this.onPressed,
    this.editMode = false,
    this.onLongPress,
    super.key,
  });
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mainAxisExtent = 175.0;
    final maxCount = (MediaQuery.of(context).size.width / mainAxisExtent).floor().clamp(1, 3);

    final crossAxisCount = users.length == 1 ? 1 : maxCount;

    final neededWidth = crossAxisCount * mainAxisExtent + (crossAxisCount - 1) * 24.0;

    final lastUsedAccount = users.sorted((a, b) => a.lastUsed.compareTo(b.lastUsed)).lastOrNull;
    final showServers = users.map((user) => user.credentials.url).toSet().length > 1;

    return SizedBox(
      width: neededWidth,
      child: ReorderableGridView.builder(
        onReorder: (oldIndex, newIndex) => ref.read(authProvider.notifier).reOrderUsers(oldIndex, newIndex),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        // It never scrolls, so nothing needs cutting off - and its clip cut
        // the focused profile's grown mark at the grid's edges.
        clipBehavior: Clip.none,
        autoScroll: true,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: (users.length == 1 ? 1 : maxCount).toInt(),
          mainAxisSpacing: 24,
          crossAxisSpacing: 24,
          mainAxisExtent: mainAxisExtent,
        ),
        itemCount: users.length,
        itemBuilder: (context, index) {
          final user = users[index];
          return Center(
            key: Key(user.id),
            child: AspectRatio(
              aspectRatio: 1.0,
              // The look's tile: its focus mark (ring, glow, or lit) round
              // the whole profile, the same as every other button.
              child: LookButton(
                role: LookRole.tile,
                height: null,
                padding: const EdgeInsets.all(10),
                fill: Colors.transparent,
                border: Colors.transparent,
                autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && lastUsedAccount != null
                    ? user.sameIdentity(lastUsedAccount)
                    : false,
                onTap: () => editMode ? onLongPress?.call(user) : onPressed?.call(user),
                onLongPress: switch (AdaptiveLayout.inputDeviceOf(context)) {
                  InputDevice.dPad || InputDevice.pointer => () => onLongPress?.call(user),
                  InputDevice.touch => null,
                },
                child: Stack(
                  children: [
                    Column(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: UserIcon(
                            labelStyle: Theme.of(context).textTheme.headlineMedium,
                            user: user,
                          ),
                        ),
                        // The name alone; a lock only when the profile asks
                        // for something before it opens.
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.max,
                          spacing: 4,
                          children: [
                            if (user.authMethod == Authentication.passcode ||
                                user.authMethod == Authentication.biometrics)
                              Icon(user.authMethod.icon, size: 16),
                            Flexible(
                              // The colour the tile gave its content: dark
                              // on a lit tile.
                              child: Builder(
                                builder: (context) => Text(
                                  user.name,
                                  maxLines: 2,
                                  softWrap: true,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                        color: DefaultTextStyle.of(context).style.color,
                                      ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        // Which server, only when there is more than one to
                        // tell apart.
                        if (showServers && user.credentials.serverName.isNotEmpty)
                          Builder(builder: (context) {
                            final ink = (DefaultTextStyle.of(context).style.color ?? Colors.white)
                                .withValues(alpha: 0.75);
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.max,
                              spacing: 4,
                              children: [
                                Icon(IconsaxPlusBold.driver_2, size: 14, color: ink),
                                Flexible(
                                  child: Text(
                                    user.credentials.serverName,
                                    maxLines: 2,
                                    softWrap: true,
                                    style: TextStyle(color: ink),
                                  ),
                                ),
                              ],
                            );
                          }),
                      ].addInBetween(const SizedBox(width: 4, height: 4)),
                    ),
                    if (editMode)
                      Align(
                        alignment: Alignment.topRight,
                        child: Card(
                          color: Theme.of(context).colorScheme.errorContainer,
                          child: const Padding(
                            padding: EdgeInsets.all(8.0),
                            child: Icon(
                              IconsaxPlusBold.edit_2,
                              size: 14,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
