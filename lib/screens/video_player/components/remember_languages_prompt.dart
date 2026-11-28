import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:iconsax_plus/iconsax_plus.dart';

import 'package:chudder/theme/button_look.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/episode_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/settings/language_preferences_model.dart';
import 'package:chudder/providers/cultures_provider.dart';
import 'package:chudder/providers/settings/language_preferences_provider.dart';
import 'package:chudder/providers/settings_sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/video_player/components/player_option_glyphs.dart';
import 'package:chudder/screens/video_player/components/player_ui.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/language_names.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/language_picker.dart';
import 'package:chudder/widgets/shared/look_action_row.dart';
import 'package:chudder/widgets/shared/look_choice_row.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';
import 'package:chudder/widgets/shared/tv_dialog_frame.dart';

final _log = Logger('Playback');

/// The languages playing right now: the audio's, and the subtitles' or off.
typedef PlayingLanguages = ({String? audio, String? subtitle, bool subtitlesOff});

PlayingLanguages? _playingLanguages(PlaybackModel? model) => languagesOf(model?.mediaStreams);

/// The languages [streams] play with their default tracks.
PlayingLanguages? languagesOf(MediaStreamsModel? streams) {
  if (streams == null) return null;
  final audio = streams.currentAudioStream;
  final sub = streams.currentSubStream;
  final subtitlesOff = sub == null || sub.index == -1;
  String? code(String? language) {
    final value = normalizeLanguage(language ?? '');
    return value.isEmpty ? null : value;
  }

  return (
    audio: audio == null || audio.index == -1 ? null : code(audio.language),
    subtitle: subtitlesOff ? null : code(sub.language),
    subtitlesOff: subtitlesOff,
  );
}

/// What a language choice made while [model] plays would be remembered for:
/// the show, for an episode; else the collection or playlist that was played,
/// while this is one of its items. Nothing for a film on its own.
LanguageScope? playbackLanguageScope(PlaybackModel model, LanguageScope? origin) {
  final item = model.item;
  if (item is EpisodeModel && item.parentId != null) {
    return LanguageScope(id: item.parentId!, name: item.seriesName ?? item.name, kind: LanguageScopeKind.series);
  }
  // A film played on its own has no queue to be found in; its collection
  // was looked up for it.
  if (origin != null && (model.queue.length <= 1 || model.queue.any((queued) => queued.id == item.id))) return origin;
  return null;
}

/// Shows that were offered and said "not now" to, while the app is open:
/// asked once is enough until next time.
final Set<String> _notNow = {};

/// Forgets every "not now", as a restart would.
@visibleForTesting
void forgetNotNow() => _notNow.clear();

/// Runs [picker] - a track picker in the player - and, when it changed the
/// audio or subtitles of a show, collection or playlist, offers to remember
/// the new languages for the rest of it. Not offered when switched off in the
/// settings, or when the choice is the one already remembered. [anchorKey] is
/// the button the picker came from: on a desk the question opens by it.
Future<T?> offerToRememberLanguages<T>(
  BuildContext context,
  Future<T?> Function() picker, {
  GlobalKey? anchorKey,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  // The picker may have been opened from a sheet that is gone by the time it
  // closes; the root navigator is still there.
  final navigator = Navigator.of(context, rootNavigator: true);
  final before = _playingLanguages(container.read(playBackModel));
  final result = await picker();

  final model = container.read(playBackModel);
  final after = _playingLanguages(model);
  if (model == null || after == null || after == before) {
    _log.info('languages: no change to offer ($before -> $after)');
    return result;
  }
  final scope = playbackLanguageScope(model, container.read(playbackOriginProvider));
  if (scope == null || !navigator.mounted) {
    _log.info('languages: ${model.item.name} belongs to no show, collection or playlist to remember for');
    return result;
  }
  // The player's own context while it is still there, so the question comes
  // up in the player's dark theme; the root navigator's otherwise.
  final host = context.mounted ? context : navigator.context;
  await askToRememberLanguages(host, container, scope, after, anchorKey: anchorKey);
  return result;
}

/// Offers to remember [languages] for [scope], unless that is switched off,
/// already remembered, or was turned down earlier while the app is open.
///
/// Up from the bottom on a phone, a small card by [anchorKey] (the subtitles
/// or audio button) on a desk, and today's dialog on a television - or
/// wherever there is neither, such as a details page on a desk.
Future<void> askToRememberLanguages(
  BuildContext context,
  ProviderContainer container,
  LanguageScope scope,
  PlayingLanguages languages, {
  GlobalKey? anchorKey,
}) async {
  final preferences = container.read(languagePreferencesProvider);
  final userId = container.read(userProvider)?.id;
  final String? skip = switch (scope) {
    _ when !preferences.askToRemember => 'switched off in the settings',
    _ when userId == null => 'nobody signed in',
    _ when _notNow.contains(scope.id) => 'turned down for ${scope.name} earlier',
    _ => null,
  };
  if (skip != null) {
    _log.info('languages: not offering for ${scope.name}: $skip');
    return;
  }
  if (userId == null) return;
  final existing = preferences.rememberedFor(userId, scope.id);
  if (existing != null &&
      existing.audioLanguage == languages.audio &&
      existing.subtitlesOff == languages.subtitlesOff &&
      existing.subtitleLanguage == languages.subtitle) {
    _log.info('languages: ${scope.name} already remembers these');
    return;
  }
  if (!context.mounted) return;
  _log.info('languages: offering to remember $languages for ${scope.name}');
  void onAnswer(bool remember, bool dontAskAgain, PlayingLanguages languages) {
    final notifier = container.read(languagePreferencesProvider.notifier);
    if (dontAskAgain) notifier.setAskToRemember(false);
    if (!remember) {
      _notNow.add(scope.id);
      return;
    }
    notifier.remember(
      RememberedLanguages(
        userId: userId,
        scopeId: scope.id,
        name: scope.name,
        kind: scope.kind,
        audioLanguage: languages.audio,
        subtitleLanguage: languages.subtitle,
        subtitlesOff: languages.subtitlesOff,
        savedAt: DateTime.now(),
      ),
    );
  }

  if (rememberLanguagesAsDialog(context, anchorKey: anchorKey)) {
    await showTvDialog(
      context: context,
      builder: (context) => RememberLanguagesDialog(scope: scope, languages: languages, onAnswer: onAnswer),
    );
    return;
  }
  await showPlayerChoice(
    context,
    title: context.localized.rememberLanguagesTitle,
    anchorKey: anchorKey,
    menuWidth: 400,
    builder: (context) => RememberLanguagesPrompt(scope: scope, languages: languages, onAnswer: onAnswer),
  );
}

/// Whether the question keeps today's dialog: on a television, and where
/// there is neither a phone's bottom edge nor a button to stand by - a side
/// panel for one question is more than it is worth.
@visibleForTesting
bool rememberLanguagesAsDialog(BuildContext context, {GlobalKey? anchorKey}) {
  if (AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad) return true;
  final anchor = anchorKey?.currentContext?.findRenderObject();
  final anchored = anchor is RenderBox && anchor.attached;
  return playerChoiceStyle(context, anchored: anchored) == PlayerChoiceStyle.sidePanel;
}

/// What both shapes of the question share: the languages, which can be
/// changed before answering, and the answer.
abstract class _RememberLanguagesQuestion extends ConsumerStatefulWidget {
  const _RememberLanguagesQuestion({required this.scope, required this.languages, required this.onAnswer, super.key});

  final LanguageScope scope;
  final PlayingLanguages languages;

  /// With the languages as they stand when answered: they can be changed
  /// in the dialog first, the tracks playing not always being the ones meant.
  final void Function(bool remember, bool dontAskAgain, PlayingLanguages languages) onAnswer;
}

abstract class _RememberLanguagesState<W extends _RememberLanguagesQuestion> extends ConsumerState<W> {
  bool _dontAskAgain = false;
  late PlayingLanguages _languages = widget.languages;

  void _answer(bool remember) {
    widget.onAnswer(remember, _dontAskAgain, _languages);
    Navigator.of(context).pop();
  }

  Future<void> _editAudio(List<CultureDto> cultures) async {
    final code = await showLanguagePicker(
      context,
      cultures: cultures,
      title: context.localized.audio(1),
      selected: _languages.audio,
    );
    final language = normalizeLanguage(code ?? '');
    if (language.isEmpty || !mounted) return;
    setState(
      () => _languages = (audio: language, subtitle: _languages.subtitle, subtitlesOff: _languages.subtitlesOff),
    );
  }

  Future<void> _editSubtitles(List<CultureDto> cultures) async {
    final code = await showLanguagePicker(
      context,
      cultures: cultures,
      title: context.localized.subtitles,
      offLabel: context.localized.off,
      selected: _languages.subtitlesOff ? '' : _languages.subtitle,
    );
    if (code == null || !mounted) return;
    final language = normalizeLanguage(code);
    setState(
      () => _languages = (
        audio: _languages.audio,
        subtitle: language.isEmpty ? null : language,
        subtitlesOff: language.isEmpty,
      ),
    );
  }

  String get _question => switch (widget.scope.kind) {
    LanguageScopeKind.series => context.localized.rememberLanguagesSeries(widget.scope.name),
    LanguageScopeKind.collection => context.localized.rememberLanguagesCollection(widget.scope.name),
    LanguageScopeKind.playlist => context.localized.rememberLanguagesPlaylist(widget.scope.name),
  };

  // A track that names no language is remembered as no choice: the server
  // keeps picking the audio.
  String _audioName(List<CultureDto> cultures) =>
      _languages.audio == null ? context.localized.languageAsServer : languageName(_languages.audio!, cultures);

  String _subtitleName(List<CultureDto> cultures) => _languages.subtitlesOff
      ? context.localized.off
      : languageName(_languages.subtitle ?? '', cultures).ifEmpty(context.localized.languageAsServer);

  String _whereRemembered(bool shared) =>
      shared ? context.localized.rememberLanguagesEveryDevice : context.localized.rememberLanguagesDeviceOnly;

  /// The question itself, the same in both shapes: the line, the two
  /// languages - each a row that opens the language picker - "don't ask
  /// again" and where it is kept.
  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cultures = ref.watch(culturesProvider);
    final shared = ref.watch(settingsSyncProvider.select((state) => state.setup.shareMemories));
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(_question, style: theme.textTheme.bodyLarge),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(context.localized.rememberLanguagesEditHint, style: quiet)),
        LookActionRow(
          leading: const PlayerOptionGlyph(PlayerOptionIcon.audio),
          title: context.localized.audio(1),
          value: _audioName(cultures),
          chevron: true,
          onTap: () => _editAudio(cultures),
        ),
        LookActionRow(
          leading: const PlayerOptionGlyph(PlayerOptionIcon.subtitles),
          title: context.localized.subtitles,
          value: _subtitleName(cultures),
          chevron: true,
          onTap: () => _editSubtitles(cultures),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: LookRowMetrics.inset,
          child: LookTile.checkbox(
            value: _dontAskAgain,
            dense: true,
            markLeading: true,
            padding: LookRowMetrics.padding,
            title: Text(context.localized.rememberLanguagesDontAsk),
            onTap: () => setState(() => _dontAskAgain = !_dontAskAgain),
          ),
        ),
        // Quiet on purpose: worth knowing, not worth reading first.
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Icon(IconsaxPlusLinear.info_circle, size: 16, color: scheme.onSurfaceVariant),
              Expanded(child: Text(_whereRemembered(shared), style: quiet)),
            ],
          ),
        ),
      ],
    );
  }

  /// The two answers, the same in both shapes.
  List<Widget> _answers(BuildContext context, {bool stretch = false}) {
    Widget grow(Widget child) => stretch ? Expanded(child: child) : child;
    return [
      grow(
        LookButton(
          role: LookRole.secondary,
          onTap: () => _answer(false),
          child: Text(context.localized.rememberLanguagesNotNow),
        ),
      ),
      grow(
        LookButton(
          role: LookRole.primary,
          autofocus: true,
          onTap: () => _answer(true),
          child: Text(context.localized.rememberLanguagesRemember),
        ),
      ),
    ];
  }
}

/// The question as a dialog, the way a television asks it.
class RememberLanguagesDialog extends _RememberLanguagesQuestion {
  const RememberLanguagesDialog({required super.scope, required super.languages, required super.onAnswer, super.key});

  @override
  ConsumerState<RememberLanguagesDialog> createState() => _RememberLanguagesDialogState();
}

class _RememberLanguagesDialogState extends _RememberLanguagesState<RememberLanguagesDialog> {
  @override
  Widget build(BuildContext context) {
    return LookAlertDialog(
      icon: const Icon(IconsaxPlusLinear.language_square),
      title: Text(context.localized.rememberLanguagesTitle),
      contentPadding: const EdgeInsets.fromLTRB(4, 16, 4, 20),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: _content(context)),
      actions: _answers(context),
    );
  }
}

/// The question in the player's own shape (spec "Remember these
/// languages"), opened by [showPlayerChoice], which carries the title and
/// the close: the same question as the dialog, the answers side by side
/// under it.
class RememberLanguagesPrompt extends _RememberLanguagesQuestion {
  const RememberLanguagesPrompt({required super.scope, required super.languages, required super.onAnswer, super.key});

  @override
  ConsumerState<RememberLanguagesPrompt> createState() => _RememberLanguagesPromptState();
}

class _RememberLanguagesPromptState extends _RememberLanguagesState<RememberLanguagesPrompt> {
  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _content(context),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Row(spacing: 8, children: _answers(context, stretch: true)),
          ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
