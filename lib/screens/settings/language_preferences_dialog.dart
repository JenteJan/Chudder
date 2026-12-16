import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/settings/client_settings_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/shared/adaptive_dialog.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/util/language_names.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/widgets/shared/alert_content.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/theme/modal_scrim.dart';
import 'package:chudder/widgets/shared/language_picker.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/focus_mark_clip.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';
import 'package:chudder/widgets/shared/look_panel.dart';

/// Everything the app keeps about languages on this device: how to play a
/// film by the language it was made in, and the choices remembered per show,
/// collection and playlist - each of which can be set back from here.
Future<void> showLanguagePreferences(BuildContext context) => showDialogAdaptive(
      context: context,
      builder: (context) => const _LanguagePreferencesView(),
    );

/// A one-line account of what a rule or remembered choice plays.
String _describe(
  BuildContext context,
  List<CultureDto> cultures, {
  required String? audio,
  required bool keepOriginal,
  required SubtitleRuleMode subtitles,
  required String? subtitleLanguage,
}) {
  final l10n = context.localized;
  final audioText = keepOriginal
      ? l10n.languageOriginalAudio
      : audio == null
          ? l10n.languageServerAudio
          : l10n.languageAudioIn(languageName(audio, cultures));
  final subtitleText = switch (subtitles) {
    SubtitleRuleMode.server => l10n.languageServerSubtitles,
    SubtitleRuleMode.off => l10n.languageSubtitlesOff,
    SubtitleRuleMode.language => subtitleLanguage == null
        ? l10n.languageServerSubtitles
        : l10n.languageSubtitlesIn(languageName(subtitleLanguage, cultures)),
  };
  return '$audioText · $subtitleText';
}

Future<String?> _pickLanguage(BuildContext context, List<CultureDto> cultures, String title, {String? selected}) async {
  final code = await showLanguagePicker(context, cultures: cultures, title: title, selected: selected);
  if (code == null) return null;
  final normalized = normalizeLanguage(code);
  return normalized.isEmpty ? null : normalized;
}

class _LanguagePreferencesView extends ConsumerWidget {
  const _LanguagePreferencesView();

  Future<void> _addRule(BuildContext context, WidgetRef ref, List<CultureDto> cultures) async {
    final language = await _pickLanguage(context, cultures, context.localized.languageRuleWhichLanguage);
    if (language == null || !context.mounted) return;
    final existing = ref.read(languagePreferencesProvider).rules.where((rule) => rule.language == language);
    await _editRule(context, ref, existing.firstOrNull ?? LanguageRule(language: language));
  }

  Future<void> _editRule(BuildContext context, WidgetRef ref, LanguageRule rule) async {
    final edited = await showTvDialog<LanguageRule>(
      barrierColor: ModalScrim.nested(context),
      context: context,
      builder: (context) => _RuleEditor(rule: rule),
    );
    if (edited != null) ref.read(languagePreferencesProvider.notifier).setRule(edited);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preferences = ref.watch(languagePreferencesProvider);
    final notifier = ref.read(languagePreferencesProvider.notifier);
    final cultures = ref.watch(culturesProvider);
    final userId = ref.watch(userProvider.select((user) => user?.id));
    final userConfiguration = ref.watch(userProvider.select((user) => user?.userConfiguration));
    final remembered = preferences.remembered.values.where((choice) => choice.userId == userId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final rules = [...preferences.rules]..sort((a, b) {
        // "Any other language" last, the rest by name.
        if (a.language == LanguageRule.anyLanguage) return 1;
        if (b.language == LanguageRule.anyLanguage) return -1;
        return languageName(a.language, cultures).compareTo(languageName(b.language, cultures));
      });
    final hasAnyRule = rules.any((rule) => rule.language == LanguageRule.anyLanguage);

    Widget header(String title, String description) =>
        LookSectionLabel(title, description: description, padding: const EdgeInsets.fromLTRB(4, 16, 4, 6));

    Widget empty(String text) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: TvDialogSurface(
        child: ActionContent(
          title: Text(context.localized.languagePreferences, style: LookPanel.titleStyle(context)),
          child: ListView(
            shrinkWrap: true,
            // Room inside the list's clip for a focused button's grown mark:
            // the add buttons sit flush with its edge.
            padding: const EdgeInsets.all(FocusMarkClip.focusMarkRoom),
            children: [
              LookTile.toggle(
                value: preferences.askToRemember,
                title: Text(context.localized.languageAskToRemember),
                subtitle: Text(context.localized.languageAskToRememberDesc),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                onTap: () => notifier.setAskToRemember(!preferences.askToRemember),
              ),
              header(context.localized.languageRulesTitle, context.localized.languageRulesDesc),
              if (rules.isEmpty) empty(context.localized.languageRulesEmpty),
              for (final rule in rules)
                _PreferenceTile(
                  icon: rule.language == LanguageRule.anyLanguage
                      ? IconsaxPlusLinear.global
                      : IconsaxPlusLinear.language_square,
                  title: rule.language == LanguageRule.anyLanguage
                      ? context.localized.languageAnyOther
                      : languageName(rule.language, cultures),
                  subtitle: _describe(
                    context,
                    cultures,
                    audio: rule.audioLanguage,
                    keepOriginal: rule.keepOriginalAudio,
                    subtitles: rule.subtitles,
                    subtitleLanguage: rule.subtitleLanguage,
                  ),
                  onTap: () => _editRule(context, ref, rule),
                  onRemove: () => notifier.removeRule(rule.language),
                  removeLabel: context.localized.languageRuleRemove,
                ),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _IconLabelButton(
                      role: LookRole.secondary,
                      icon: IconsaxPlusLinear.add,
                      label: context.localized.languageRuleAdd,
                      onTap: () => _addRule(context, ref, cultures),
                    ),
                    if (!hasAnyRule)
                      _IconLabelButton(
                        role: LookRole.plain,
                        icon: IconsaxPlusLinear.global,
                        label: context.localized.languageRuleAddAny,
                        onTap: () => _editRule(context, ref, const LanguageRule(language: LanguageRule.anyLanguage)),
                      ),
                  ],
                ),
              ),
              header(context.localized.languageRememberedTitle, context.localized.languageRememberedDesc),
              if (remembered.isEmpty) empty(context.localized.languageRememberedEmpty),
              for (final choice in remembered)
                _PreferenceTile(
                  icon: switch (choice.kind) {
                    LanguageScopeKind.series => IconsaxPlusLinear.video_vertical,
                    LanguageScopeKind.collection => IconsaxPlusLinear.archive_book,
                    LanguageScopeKind.playlist => IconsaxPlusLinear.music_playlist,
                  },
                  title: choice.name,
                  subtitle: _describe(
                    context,
                    cultures,
                    audio: choice.audioLanguage,
                    keepOriginal: false,
                    subtitles: choice.subtitlesOff
                        ? SubtitleRuleMode.off
                        : (choice.subtitleLanguage == null ? SubtitleRuleMode.server : SubtitleRuleMode.language),
                    subtitleLanguage: choice.subtitleLanguage,
                  ),
                  onRemove: () => notifier.forget(choice.key),
                  removeLabel: context.localized.languageRememberedReset,
                ),
              if (remembered.length > 1 && userId != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: _IconLabelButton(
                    role: LookRole.plain,
                    icon: IconsaxPlusLinear.refresh_left_square,
                    label: context.localized.languageRememberedResetAll,
                    onTap: () => notifier.forgetAllOf(userId),
                  ),
                ),
              // The server's own memory, for every app on the account: the
              // track picked for one episode taken again for the next. Here,
              // beside the choices this device remembers, not in the player
              // settings where it read as a second, different memory.
              if (userConfiguration != null) ...[
                header(context.localized.languageAccountMemoryTitle, context.localized.languageAccountMemoryDesc),
                LookTile.toggle(
                  value: userConfiguration.rememberAudioSelections ?? true,
                  title: Text(context.localized.rememberAudioSelections),
                  subtitle: Text(context.localized.rememberAudioSelectionsDesc),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  onTap: () => ref.read(userProvider.notifier).setRememberAudioSelections(),
                ),
                LookTile.toggle(
                  value: userConfiguration.rememberSubtitleSelections ?? true,
                  title: Text(context.localized.rememberSubtitleSelections),
                  subtitle: Text(context.localized.rememberSubtitleSelectionsDesc),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  onTap: () => ref.read(userProvider.notifier).setRememberSubtitleSelections(),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(IconsaxPlusLinear.info_circle, size: 16, color: scheme.onSurfaceVariant),
                  Expanded(
                    child: Text(
                      context.localized.languagePreferencesDeviceOnly,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            LookDialogAction(
              label: context.localized.done,
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rule or a remembered choice: the row edits it (a rule), the button
/// beside it - right from the row on a remote - takes it away.
class _PreferenceTile extends StatelessWidget {
  const _PreferenceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onRemove,
    required this.removeLabel,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final VoidCallback onRemove;
  final String removeLabel;

  @override
  Widget build(BuildContext context) {
    return LookActionRow(
      leading: Icon(icon),
      title: title,
      subtitle: subtitle,
      chevron: onTap != null,
      // A remembered choice has nothing to edit, but is still a stop to read
      // it by and to go right from.
      onTap: onTap ?? () {},
      beside: LookButton(
        role: LookRole.plain,
        tooltip: removeLabel,
        width: 40,
        height: 40,
        padding: EdgeInsets.zero,
        onTap: onRemove,
        child: const Icon(IconsaxPlusLinear.trash, size: 20),
      ),
    );
  }
}

/// A button with an icon before its words, in the look.
class _IconLabelButton extends StatelessWidget {
  const _IconLabelButton({required this.role, required this.icon, required this.label, required this.onTap});

  final LookRole role;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return LookButton(
      role: role,
      onTap: onTap,
      icon: Icon(icon),
      child: Text(label),
    );
  }
}

/// How films made in one language play: the audio, kept original or dubbed,
/// and the subtitles.
class _RuleEditor extends ConsumerStatefulWidget {
  const _RuleEditor({required this.rule});
  final LanguageRule rule;

  @override
  ConsumerState<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends ConsumerState<_RuleEditor> {
  late LanguageRule _rule = widget.rule;

  /// The language the person reads and listens in, to start a dub or a
  /// subtitle choice from: the account's preference for [audio] or subtitles
  /// on the server, else the language the app is shown in.
  String _usualLanguage({required bool audio}) {
    final config = ref.read(userProvider)?.userConfiguration;
    final fromAccount = normalizeLanguage(
      (audio ? config?.audioLanguagePreference : config?.subtitleLanguagePreference) ?? '',
    );
    if (fromAccount.isNotEmpty) return fromAccount;
    final locale = ref.read(clientSettingsProvider).selectedLocale ?? Localizations.localeOf(context);
    return normalizeLanguage(locale.languageCode);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cultures = ref.watch(culturesProvider);
    final any = _rule.language == LanguageRule.anyLanguage;
    final languageLabel = any ? context.localized.languageAnyOther : languageName(_rule.language, cultures);

    Widget label(String text) => LookSectionLabel(text, padding: const EdgeInsets.only(top: 12, bottom: 6));

    Widget languageButton(String? code, String placeholder, ValueChanged<String> onPicked) => _IconLabelButton(
          role: LookRole.secondary,
          icon: IconsaxPlusLinear.language_square,
          label: code == null ? placeholder : languageName(code, cultures),
          onTap: () async {
            final picked = await _pickLanguage(context, cultures, placeholder, selected: code);
            if (picked != null) onPicked(picked);
          },
        );

    final dubbed = !_rule.keepOriginalAudio;
    final canSave = (!dubbed || _rule.audioLanguage != null) &&
        (_rule.subtitles != SubtitleRuleMode.language || _rule.subtitleLanguage != null);

    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.language_square),
      title: Text(any ? context.localized.languageAnyOther : context.localized.languageRuleFor(languageLabel)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                any ? context.localized.languageRuleAnyDesc : context.localized.languageRuleDesc(languageLabel),
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              label(context.localized.audio(1)),
              LookChoiceChips<bool>(
                selected: _rule.keepOriginalAudio,
                options: {
                  true: context.localized.languageKeepOriginal,
                  false: context.localized.languagePreferDub,
                },
                onSelected: (value) => setState(() => _rule = _rule.copyWith(
                      keepOriginalAudio: value,
                      audioLanguage: value || _rule.audioLanguage != null ? null : () => _usualLanguage(audio: true),
                    )),
              ),
              if (dubbed) ...[
                const SizedBox(height: 8),
                languageButton(
                  _rule.audioLanguage,
                  context.localized.languagePickDub,
                  (code) => setState(() => _rule = _rule.copyWith(audioLanguage: () => code)),
                ),
                const SizedBox(height: 4),
                Text(
                  context.localized.languageDubFallback,
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
              label(context.localized.subtitles),
              LookChoiceChips<SubtitleRuleMode>(
                selected: _rule.subtitles,
                options: {
                  SubtitleRuleMode.server: context.localized.languageAsServer,
                  SubtitleRuleMode.off: context.localized.off,
                  SubtitleRuleMode.language: context.localized.languageALanguage,
                },
                onSelected: (value) => setState(() => _rule = _rule.copyWith(
                      subtitles: value,
                      subtitleLanguage: value != SubtitleRuleMode.language || _rule.subtitleLanguage != null
                          ? null
                          : () => _usualLanguage(audio: false),
                    )),
              ),
              if (_rule.subtitles == SubtitleRuleMode.language) ...[
                const SizedBox(height: 8),
                languageButton(
                  _rule.subtitleLanguage,
                  context.localized.languagePickSubtitles,
                  (code) => setState(() => _rule = _rule.copyWith(subtitleLanguage: () => code)),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        LookDialogAction.cancel(
          label: context.localized.cancel,
          onTap: () => Navigator.of(context).pop(),
        ),
        // Always pressable, only doing nothing until a language is picked: a
        // button with nothing to do leaves the focus tree, and a remote on it
        // when it changed lost its place.
        LookDialogAction(
          label: context.localized.save,
          onTap: () {
            if (canSave) Navigator.of(context).pop(_rule);
          },
        ),
      ],
    );
  }
}
