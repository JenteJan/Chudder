import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/providers/control_panel/control_users_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/routes/auto_router.gr.dart';
import 'package:chudder/screens/control_panel/widgets/auth_link_dialog.dart';
import 'package:chudder/screens/control_panel/widgets/control_users_create.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/user_icon.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/humanize_duration.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/refresh_state.dart';
import 'package:chudder/widgets/shared/ensure_visible.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_menu.dart';
import 'package:chudder/widgets/shared/modal_bottom_sheet.dart';
import 'package:chudder/widgets/shared/pull_to_refresh.dart';

@RoutePage()
class ControlUsersPage extends ConsumerWidget {
  const ControlUsersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentUser = ref.watch(userProvider);
    final users = ref.watch(controlUsersProvider.select((value) => value.users));
    final provider = ref.read(controlUsersProvider.notifier);
    return PullToRefresh(
      child: (context) => SettingsScaffold(
        label: context.localized.users,
        itemSpacing: 12,
        items: [
          // The page's title says Users already: no second heading, the
          // add button at the head of the list in its own width, on the
          // page's gutter with the list.
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Builder(builder: (context) {
              return LookButton(
                role: LookRole.primary,
                onTap: () async {
                  await openUserCreateDialog(context);
                  if (context.mounted) context.refreshData();
                },
                icon: const Icon(Icons.add),
                child: Text(context.localized.createNewUser),
              );
            }),
          ),
          ...settingsListGroup(
            context,
            null,
            users.mapIndexed(
              (index, user) {
                final userActions = [
                  ItemActionButton(
                    action: () {
                      final server = currentUser?.credentials.url;
                      final seerr = currentUser?.seerrCredentials?.serverUrl;
                      openAuthLinkDialog(
                        context,
                        serverUrl: server ?? "",
                        seerrUrl: seerr,
                        user: user,
                      );
                    },
                    label: Text(context.localized.generateLoginLink(user.name)),
                    icon: const Icon(Icons.qr_code),
                  ),
                  ItemActionButton(
                    action: user.id == ref.read(userProvider)?.id
                        ? null
                        : () {
                            showDefaultAlertDialog(
                              context,
                              context.localized.deleteUserTitle(user.name),
                              context.localized.deleteUserDesc(user.name),
                              (context) async {
                                provider.deleteUser(user.id);
                                Navigator.of(context).pop();
                              },
                              context.localized.delete,
                              (context) => context.pop(),
                              context.localized.cancel,
                            );
                          },
                    label: Text(context.localized.delete),
                    icon: const Icon(IconsaxPlusBold.profile_delete),
                    danger: true,
                  ),
                ];
                // A row of the look's settings group: its card in every look
                // (glass's see-through pane, not an opaque slab) and the
                // look's own focus mark.
                return LookButton(
                  role: LookRole.row,
                  height: null,
                  padding: EdgeInsets.zero,
                  autofocus: AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad && index == 0,
                  onFocusChanged: (value) {
                    if (value) context.ensureVisible();
                  },
                  onTap: () => context.tabsRouter.navigate(ControlUserEditRoute(userId: user.id)),
                  onLongPress: () {
                    showBottomSheetPill(
                      context: context,
                      content: (context, controller) {
                        return ListView(
                          controller: controller,
                          shrinkWrap: true,
                          children: userActions.listTileItems(
                            context,
                            useIcons: true,
                          ),
                        );
                      },
                    );
                  },
                  onSecondaryTapDown: (globalPos) =>
                      _showContextMenu(context, ref, globalPos.globalPosition, userActions),
                  child: _UserListItem(user: user),
                );
              },
            ).toList(),
          ),
        ],
      ),
      onRefresh: () => provider.fetchUsers(),
    );
  }

  Future<void> _showContextMenu(
      BuildContext context, WidgetRef ref, Offset globalPos, List<ItemAction> otherActions) async {
    final position = RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx, globalPos.dy);
    await showLookMenu(
      context: context,
      position: position,
      items: otherActions.popupMenuItems(useIcons: true),
    );
  }
}

class _UserListItem extends StatelessWidget {
  final AccountModel user;
  const _UserListItem({required this.user});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The colour the row gave its content (dark on a lit row).
    final content = DefaultTextStyle.of(context).style.color ?? theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 12, 8),
      child: Row(
        spacing: 12,
        children: [
          SizedBox.square(
            dimension: 48,
            child: UserIcon(
              size: const Size.square(48),
              labelStyle: theme.textTheme.titleLarge,
              user: user,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  user.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(color: content),
                ),
                Text(
                  "${context.localized.lastActivity} ${user.lastUsed.timeAgo(context) ?? ""}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: content.withValues(alpha: 0.7)),
                ),
              ],
            ),
          ),
          // It opens the user's page.
          Icon(IconsaxPlusLinear.arrow_right_3, size: 20, color: content.withValues(alpha: 0.6)),
        ],
      ),
    );
  }
}
