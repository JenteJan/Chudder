import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart' as enums;
import 'package:chudder/models/seerr_credentials_model.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/home_preferences_provider.dart';
import 'package:chudder/providers/incognito_mode_provider.dart';
import 'package:chudder/providers/seerr_user_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/update_notifications_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/settings/settings_scaffold.dart';
import 'package:chudder/screens/settings/widgets/home_preferences_editors.dart';
import 'package:chudder/screens/settings/widgets/password_reset_dialog.dart';
import 'package:chudder/screens/settings/widgets/bazarr_connection_dialog.dart';
import 'package:chudder/screens/settings/widgets/seerr_connection_dialog.dart';
import 'package:chudder/screens/settings/widgets/settings_label_divider.dart';
import 'package:chudder/screens/settings/widgets/settings_list_group.dart';
import 'package:chudder/screens/settings/widgets/settings_message_box.dart';
import 'package:chudder/screens/shared/authenticate_button_options.dart';
import 'package:chudder/screens/shared/input_fields.dart';
import 'package:chudder/seerr/seerr_models.dart';
import 'package:chudder/services/battery_optimization.dart';
import 'package:chudder/services/notification_service.dart';
import 'package:chudder/util/jellyfin_extension.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/simple_duration_picker.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/language_picker.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/item_actions.dart';

@RoutePage()
class ProfileSettingsPage extends ConsumerStatefulWidget {
  const ProfileSettingsPage({super.key});

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _UserSettingsPageState();
}

class _UserSettingsPageState extends ConsumerState<ProfileSettingsPage> with WidgetsBindingObserver {
  bool? enabledBatteryOptimization;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      checkBatteryOptimization();
      ref.read(homePreferencesProvider.notifier).load();
    });
  }

  Future<bool> checkBatteryOptimization() async {
    if (!kIsWeb && Platform.isAndroid) {
      final optimizing = !(await BatteryOptimization.isIgnoringBatteryOptimizations());
      setState(() {
        enabledBatteryOptimization = optimizing;
      });
      return optimizing;
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      checkBatteryOptimization();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      label: context.localized.settingsProfileTitle,
      items: buildProfileSettingsItems(
        context,
        ref,
        enabledBatteryOptimization: enabledBatteryOptimization,
        onOpenBatteryOptimization: () async {
          await BatteryOptimization.openBatteryOptimizationSettings();
          if (!mounted) return;
          await checkBatteryOptimization();
        },
      ),
    );
  }
}

/// The profile settings rows, split out so the settings search can build and
/// match them without the page being open.
List<Widget> buildProfileSettingsItems(
  BuildContext context,
  WidgetRef ref, {
  bool? enabledBatteryOptimization,
  VoidCallback? onOpenBatteryOptimization,
}) {
  final user = ref.watch(userProvider);
  final seerrUser = ref.watch(seerrUserProvider);
  final cultures = ref.watch(culturesProvider);
  final clientSettings = ref.watch(clientSettingsProvider);
  final lastUpdateAt = ref.watch(notificationsProvider).updatedAt;

  final allowedSubModes = {
    enums.SubtitlePlaybackMode.$default,
    enums.SubtitlePlaybackMode.smart,
    enums.SubtitlePlaybackMode.onlyforced,
    enums.SubtitlePlaybackMode.always,
    enums.SubtitlePlaybackMode.none,
  };
  return [
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.settingsSecurity),
      [
        // Asking at launch and locking again after a while away are
        // questions of the lock: with none they were rows that did nothing.
        SettingsWithDependents(
          show: user?.authMethod.shouldLock == true,
          parent: SettingsListTile(
            label: Text(context.localized.settingSecurityApplockTitle),
            subLabel: Text(user?.authMethod.name(context) ?? ""),
            onTap: () => showAuthOptionsDialogue(
              context,
              user!,
              (newUser) {
                ref.read(userProvider.notifier).updateUser(newUser);
              },
            ),
          ),
          dependents: [
            SettingsListTileCheckbox(
              label: Text(context.localized.profileSettingsOpenAuthAtLaunch),
              value: user?.askForAuthOnLaunch ?? false,
              onChanged: (val) async {
                if (user == null || val == null) return;
                ref.read(userProvider.notifier).updateUser(
                      user.copyWith(askForAuthOnLaunch: val),
                    );
              },
            ),
            const _LockTimeOutSetting(),
          ],
        ),
        SettingsListTile(
          label: Text(context.localized.password),
          onTap: () => openPasswordResetDialog(context),
        ),
      ],
    ),
    const SizedBox(height: 16),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.subtitles),
      [
        Builder(builder: (context) {
          final anyLanguageLabel = context.localized.anyLanguage;
          final subtitleLanguagePreference = user?.userConfiguration?.subtitleLanguagePreference?.trim().toLowerCase();
          final hasSubtitleLanguagePreference = subtitleLanguagePreference?.isNotEmpty == true;

          final currentCulture = cultures.firstWhereOrNull(
            (e) => e.matchesLanguageCode(subtitleLanguagePreference),
          );
          final current = !hasSubtitleLanguagePreference
              ? anyLanguageLabel
              : currentCulture == null
                  ? context.localized.unknown
                  : cultureLabel(currentCulture);

          // The app's language picker, searchable, rather than a menu of
          // every language the server knows - hundreds, with no search.
          Future<void> pick() async {
            final code = await showLanguagePicker(
              context,
              cultures: cultures,
              title: context.localized.settingsProfileSubtitleLanguage,
              offLabel: anyLanguageLabel,
              selected: hasSubtitleLanguagePreference ? subtitleLanguagePreference : '',
            );
            if (code == null) return;
            ref.read(userProvider.notifier).updateSubtitleLanguagePreference(code.isEmpty ? null : code);
          }

          return SettingsListTile(
            label: Text(context.localized.settingsProfileSubtitleLanguage),
            enabled: cultures.isNotEmpty,
            onTap: cultures.isEmpty ? null : pick,
            trailing: ExcludeFocus(
              child: LookButton(
                role: LookRole.secondary,
                height: null,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                onTap: cultures.isEmpty ? null : pick,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Flexible(
                      child: Text(
                        current,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down),
                  ],
                ),
              ),
            ),
          );
        }),
        SettingsListTileEnum(
          label: Text(context.localized.settingsProfileSubtitleMode),
          current: user?.userConfiguration?.subtitleMode?.label(context) ?? context.localized.none,
          itemBuilder: (context) => allowedSubModes
              .map(
                (mode) => ItemActionButton(
                  selected: user?.userConfiguration?.subtitleMode == mode,
                  label: Text(mode.label(context)),
                  action: () {
                    ref.read(userProvider.notifier).updateSubtitleMode(mode);
                  },
                ),
              )
              .toList(),
        ),
        // Bazarr is where the subtitles come from: with the language and the
        // mode, not in a second "Subtitles" group further down the page.
        SettingsListTile(
          label: const Text('Bazarr'),
          subLabel: Text(bazarrStatusLabel(context, user?.bazarrCredentials)),
          onTap: () => showBazarrConnectionDialog(context),
        ),
      ],
    ),
    if (ref.watch(supportsNotificationsProvider)) ...[
      const SizedBox(height: 16),
      ...settingsListGroup(
        context,
        SettingsLabelDivider(label: context.localized.notifications),
        [
          Column(
            children: [
              SettingsListTileEnum(
                label: Text(context.localized.updateCheckInterval),
                subLabel: Text(context.localized.updateCheckIntervalDesc),
                current: timePickerString(context, clientSettings.updateNotificationsInterval),
                itemBuilder: (context) {
                  final durations = const [
                    Duration(minutes: 15),
                    Duration(minutes: 30),
                    Duration(hours: 1),
                    Duration(hours: 3),
                    Duration(hours: 6),
                    Duration(hours: 12),
                    Duration(days: 1),
                  ];
                  return durations.map((duration) {
                    return ItemActionButton(
                      label: Text(timePickerString(context, duration)),
                      action: () => ref.read(clientSettingsProvider.notifier).setUpdateNotificationsInterval(duration),
                    );
                  }).toList();
                },
              ),
              if (lastUpdateAt != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      context.localized.lastUpdateAt(lastUpdateAt, lastUpdateAt),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: Theme.of(context).textTheme.bodyMedium?.color?.withAlpha(155),
                          ),
                    ),
                  ),
                ),
              SettingsMessageBox(
                context.localized.notificationsIntervalClientReminder,
                messageType: MessageType.info,
              ),
              if (enabledBatteryOptimization == true)
                SettingsMessageBox(
                  context.localized.batteryOptimizationDesc,
                  messageType: MessageType.warning,
                  onTap: onOpenBatteryOptimization,
                ),
              if (!kIsWeb && Platform.isIOS)
                SettingsMessageBox(
                  context.localized.notificationTimerIOSWarning,
                  messageType: MessageType.info,
                ),
            ],
          ),
          SettingsListTileCheckbox(
            label: Text(context.localized.showNewItemNotificationTitle),
            value: user?.updateNotificationsEnabled ?? false,
            onChanged: (val) async {
              final current = ref.read(userProvider);
              if (current == null || val == null) return;

              ref.read(userProvider.notifier).userState = current.copyWith(updateNotificationsEnabled: val);

              if (val) {
                await NotificationService.requestPermission();
                await ref.read(updateNotificationsProvider).registerBackgroundTask();
              } else {
                await ref.read(updateNotificationsProvider).conditionallyUnregisterBackgroundTask();
              }
            },
          ),
          SettingsListTileCheckbox(
            label: Text(context.localized.includeHiddenItems),
            subLabel: Text(context.localized.includeHiddenItemsDesc),
            value: user?.includeHiddenViews ?? false,
            onChanged: user?.updateNotificationsEnabled ?? false
                ? (val) async {
                    final current = ref.read(userProvider);
                    if (current == null || val == null) return;
                    ref.read(userProvider.notifier).userState = current.copyWith(
                      includeHiddenViews: val,
                    );
                    await ref.read(updateNotificationsProvider).registerBackgroundTask();
                  }
                : null,
          ),
          if (kDebugMode) ...[
            SettingsListTile(
              label: const Text('Show notification (debug)'),
              onTap: () async => await ref.read(updateNotificationsProvider).executeBackgroundTask(),
            ),
            SettingsListTile(
              label: const Text('Cancel all tasks (debug)'),
              onTap: () async => await ref.read(updateNotificationsProvider).cancelAllTasks(),
            ),
          ],
        ],
      ),
    ],
    const SizedBox(height: 16),
    ...settingsListGroup(
      context,
      const SettingsLabelDivider(label: "Seerr"),
      [
        SettingsListTile(
          label: Text(context.localized.seerr),
          subLabel: Text(_seerrStatusLabel(context, user?.seerrCredentials, seerrUser)),
          onTap: () => showSeerrConnectionDialog(context),
        ),
        if (seerrUser?.canManageRequests ?? false)
          SettingsListTileCheckbox(
            label: Text(context.localized.seerrRequestNotifications),
            value: user?.seerrRequestsEnabled ?? false,
            onChanged: (val) async {
              final current = ref.read(userProvider);
              if (current == null || val == null) return;

              ref.read(userProvider.notifier).userState = current.copyWith(seerrRequestsEnabled: val);

              if (val) {
                await NotificationService.requestPermission();
                await ref.read(updateNotificationsProvider).registerBackgroundTask();
              } else {
                await ref.read(updateNotificationsProvider).conditionallyUnregisterBackgroundTask();
              }
            },
          ),
      ],
    ),
    const SizedBox(height: 16),
    const LibraryOrderEditor(),
    const SizedBox(height: 16),
    ...settingsListGroup(
      context,
      SettingsLabelDivider(label: context.localized.advanced),
      [
        SettingsListTile(
          label: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 8,
            children: [
              if (user?.credentials.localUrl?.isNotEmpty == true)
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: ref.watch(localConnectionAvailableProvider)
                        ? Colors.greenAccent
                        : Theme.of(context).colorScheme.error,
                    shape: BoxShape.circle,
                  ),
                ),
              Text(context.localized.settingsLocalUrlTitle),
            ],
          ),
          subLabel: Text(user?.credentials.localUrl ?? context.localized.none),
          onTap: () {
            openSimpleTextInput(
              context,
              user?.credentials.localUrl,
              (value) => ref.read(userProvider.notifier).setLocalURL(value),
              context.localized.settingsLocalUrlSetTitle,
              context.localized.settingsLocalUrlSetDesc,
            );
          },
        ),
        SettingsListTileCheckbox(
          label: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 8,
            children: [
              Text(context.localized.incognitoModeLocal),
            ],
          ),
          // What is in effect, the debug build's default included.
          value: ref.watch(incognitoProvider),
          subLabel: Text(context.localized.incognitoModeDesc),
          onChanged: (value) => ref.read(userProvider.notifier).setIncognitoMode(value ?? false),
        ),
      ],
    ),
  ];
}

String _seerrStatusLabel(
  BuildContext context,
  SeerrCredentialsModel? credentials,
  SeerrUserModel? seerrUser,
) {
  if (credentials == null || credentials.serverUrl.isEmpty) return context.localized.seerrNotConfigured;

  if (credentials.sessionCookie.isNotEmpty || credentials.apiKey.isNotEmpty) {
    if (seerrUser == null) {
      return context.localized.seerrLoadingUser;
    }
    final displayName =
        seerrUser.displayName ?? seerrUser.username ?? seerrUser.email ?? context.localized.seerrUnknownUser;
    return context.localized.loggedInAs(displayName);
  }

  return context.localized.none;
}

/// How long the app may be away - in the background, or minimised - before
/// it asks for the lock again.
class _LockTimeOutSetting extends ConsumerWidget {
  const _LockTimeOutSetting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timeOut = ref.watch(clientSettingsProvider.select((value) => value.timeOut));
    return SettingsListTile(
      label: Text(context.localized.timeOut),
      subLabel: Text(timePickerString(context, timeOut)),
      onTap: () async {
        final picked = await showSimpleDurationPicker(context: context, initialValue: timeOut ?? const Duration());
        if (picked == null) return;
        ref
            .read(clientSettingsProvider.notifier)
            .setTimeOut(
              picked != Duration.zero ? Duration(minutes: picked.inMinutes, seconds: picked.inSeconds % 60) : null,
            );
      },
    );
  }
}
