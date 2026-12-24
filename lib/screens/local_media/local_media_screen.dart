import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:auto_route/auto_route.dart';
import 'package:collection/collection.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';
import 'package:chudder/models/local_media/local_media_scanner.dart';
import 'package:chudder/models/playback/local_playback_model.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/details_screens/components/item_toggle_buttons.dart';
import 'package:chudder/screens/local_media/local_media_match_dialog.dart';
import 'package:chudder/screens/shared/chudder_icon.dart';
import 'package:chudder/screens/shared/fladder_notification_overlay.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/adaptive_layout/adaptive_layout.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/local_media_play.dart';
import 'package:chudder/util/local_file_access.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/util/pick_folder.dart';
import 'package:chudder/util/size_formatting.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/widgets/shared/look_section_label.dart';
import 'package:chudder/widgets/shared/look_spinner.dart';
import 'package:chudder/widgets/shared/empty_state.dart';

/// Asks the system for files and folders. A fake in the tests.
abstract class LocalMediaPicker {
  /// Video files picked, by path; empty when the dialog was cancelled.
  Future<List<String>> pickFiles(BuildContext context);
  Future<String?> pickFolder(BuildContext context);

  /// Whether single files can be picked here. Android hands a picked file
  /// over as a copy in the app's cache - a film copied before it plays - so
  /// it takes folders only.
  bool get canPickFiles;
}

class SystemLocalMediaPicker implements LocalMediaPicker {
  const SystemLocalMediaPicker();

  @override
  bool get canPickFiles => defaultTargetPlatform != TargetPlatform.android;

  @override
  Future<List<String>> pickFiles(BuildContext context) async {
    final files = await FilePicker.pickFiles(
      dialogTitle: context.localized.localFilesAddFiles,
      type: FileType.custom,
      allowedExtensions: localVideoExtensions.toList(),
    );
    return files.map((file) => file.path).nonNulls.toList();
  }

  @override
  Future<String?> pickFolder(BuildContext context) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      // The videos in a shared folder are readable with the media
      // permission; before Android 13 that is the storage one.
      final videos = await Permission.videos.request();
      if (!videos.isGranted) {
        final storage = await Permission.storage.request();
        if (!storage.isGranted) {
          if (context.mounted) FladderSnack.show(context.localized.localFilesPermissionDenied, context: context);
          return null;
        }
      }
    }
    if (!context.mounted) return null;
    return pickFolderPath(dialogTitle: context.localized.localFilesAddFolder);
  }
}

final localMediaPickerProvider = Provider<LocalMediaPicker>((ref) => const SystemLocalMediaPicker());

/// Video files and folders on this device, matched to what they are and
/// played like the library's own.
@RoutePage()
class LocalMediaScreen extends ConsumerWidget {
  const LocalMediaScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: MediaQuery.paddingOf(context),
        child: const LocalMediaView(),
      ),
    );
  }
}

/// The page's content, apart from its route for the tests.
class LocalMediaView extends ConsumerWidget {
  const LocalMediaView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Not the whole state: a file matched, or a scan starting, leaves the
    // groups as they are.
    final groups = ref.watch(localMediaGroupsProvider);
    final folders = ref.watch(localMediaProvider.select((state) => state.folders));
    final empty = ref.watch(localMediaProvider.select((state) => state.entries.isEmpty));
    final padding = AdaptiveLayout.adaptivePadding(context);
    final theme = Theme.of(context);
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: padding.copyWith(top: 8),
          sliver: SliverToBoxAdapter(
            // The page title as the other pages set theirs: on the left,
            // beside the way back.
            child: Row(
              spacing: 8,
              children: [
                if (Navigator.of(context).canPop())
                  LookIconButton(
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onTap: () => Navigator.of(context).maybePop(),
                    icon: const BackButtonIcon(),
                  ),
                Expanded(
                  child: Text(
                    context.localized.localFilesTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineLarge,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: padding.copyWith(top: 12, bottom: 4),
          sliver: const SliverToBoxAdapter(child: _LocalMediaToolbar()),
        ),
        if (empty)
          const SliverFillRemaining(hasScrollBody: false, child: _LocalMediaEmpty())
        else ...[
          for (final (groupIndex, group) in groups.indexed) ...[
            SliverPadding(
              padding: padding.copyWith(top: 20, bottom: 4),
              sliver: SliverToBoxAdapter(
                child: LookSectionLabel(
                  group.label ?? (group.films ? context.localized.localFilesFilms : context.localized.localFilesShows),
                  large: true,
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
            SliverPadding(
              padding: padding,
              sliver: SliverGrid.builder(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 640,
                  mainAxisExtent: 120,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 4,
                ),
                itemCount: group.entries.length,
                itemBuilder: (context, index) => FocusProvider(
                  autoFocus: dPad && groupIndex == 0 && index == 0,
                  child: LocalMediaRow(entry: group.entries[index]),
                ),
              ),
            ),
          ],
          if (folders.isNotEmpty) ...[
            SliverPadding(
              padding: padding.copyWith(top: 24, bottom: 4),
              sliver: SliverToBoxAdapter(
                child: LookSectionLabel(context.localized.localFilesFolders, large: true, padding: EdgeInsets.zero),
              ),
            ),
            SliverPadding(
              padding: padding.copyWith(bottom: 32),
              sliver: SliverList.builder(
                itemCount: folders.length,
                itemBuilder: (context, index) => _FolderRow(folder: folders[index]),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// The page's buttons, and what is going on: apart from the list, which
/// counting down the files being matched would draw again for each one.
class _LocalMediaToolbar extends ConsumerWidget {
  const _LocalMediaToolbar();

  Future<void> _addFiles(BuildContext context, WidgetRef ref) async {
    final paths = await ref.read(localMediaPickerProvider).pickFiles(context);
    if (paths.isEmpty || !context.mounted) return;
    final added = await ref.read(localMediaProvider.notifier).addFiles(paths);
    if (context.mounted) _reportAdded(context, added);
  }

  Future<void> _addFolder(BuildContext context, WidgetRef ref) async {
    final folder = await ref.read(localMediaPickerProvider).pickFolder(context);
    if (folder == null || folder.isEmpty || !context.mounted) return;
    final added = await ref.read(localMediaProvider.notifier).addFolder(folder);
    if (context.mounted) _reportAdded(context, added);
  }

  void _reportAdded(BuildContext context, int added) => FladderSnack.show(
        added > 0 ? context.localized.localFilesAdded(added) : context.localized.localFilesNothingNew,
        context: context,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final empty = ref.watch(localMediaProvider.select((state) => state.entries.isEmpty));
    final scanning = ref.watch(localMediaProvider.select((state) => state.scanning));
    final matching = ref.watch(localMediaProvider.select((state) => state.matching.length));
    final picker = ref.watch(localMediaPickerProvider);
    final theme = Theme.of(context);
    final dPad = AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // With nothing here yet, adding is what the page is for: a
        // remote starts on it.
        LookButton(
          role: empty ? LookRole.primary : LookRole.secondary,
          autofocus: empty && dPad,
          icon: const Icon(IconsaxPlusLinear.folder_add),
          onTap: scanning ? null : () => _addFolder(context, ref),
          child: Text(context.localized.localFilesAddFolder),
        ),
        if (picker.canPickFiles)
          LookButton(
            role: LookRole.secondary,
            icon: const Icon(IconsaxPlusLinear.video_add),
            onTap: scanning ? null : () => _addFiles(context, ref),
            child: Text(context.localized.localFilesAddFiles),
          ),
        if (!empty) ...[
          LookButton(
            role: LookRole.secondary,
            icon: const Icon(IconsaxPlusLinear.refresh),
            onTap: scanning ? null : () => ref.read(localMediaProvider.notifier).rescan(),
            child: Text(context.localized.localFilesRescan),
          ),
          LookButton(
            role: LookRole.secondary,
            icon: const Icon(IconsaxPlusLinear.search_normal_1),
            onTap: matching > 0 ? null : () => ref.read(localMediaProvider.notifier).matchAll(again: true),
            child: Text(context.localized.localFilesMatchAgain),
          ),
        ],
        if (scanning || matching > 0)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const SizedBox.square(dimension: 18, child: LookSpinner()),
              Text(
                scanning ? context.localized.localFilesScanning : context.localized.localFilesMatching(matching),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
      ],
    );
  }
}

/// Picks [folder] again so the app may read it (see
/// LocalMediaNotifier.regrantFolder): its files keep their progress.
Future<void> regrantLocalFolder(BuildContext context, WidgetRef ref, String folder) async {
  final picked = await ref.read(localMediaPickerProvider).pickFolder(context);
  if (picked == null || picked.isEmpty || !context.mounted) return;
  final same = await ref.read(localMediaProvider.notifier).regrantFolder(folder, picked);
  if (!same && context.mounted) {
    FladderSnack.show(context.localized.localFilesPickSameFolder(p.basename(folder)), context: context);
  }
}

/// Gives the app back a file it may no longer read: its folder picked again
/// when it came with one, else the file itself.
Future<void> regrantLocalEntry(BuildContext context, WidgetRef ref, LocalMediaEntry entry) async {
  final folder = entry.folder;
  if (folder != null) return regrantLocalFolder(context, ref, folder);
  final picker = ref.read(localMediaPickerProvider);
  if (!picker.canPickFiles) return;
  final paths = await picker.pickFiles(context);
  if (paths.isEmpty || !context.mounted) return;
  final same = paths.where((path) => localMediaIdFor(path) == entry.id).toList();
  if (same.isEmpty) {
    FladderSnack.show(context.localized.localFilesPickSameFile(entry.fileName), context: context);
    return;
  }
  await ref.read(localMediaProvider.notifier).addFiles(same);
}

/// A group of rows under one heading: the films, or one show's episodes.
class LocalMediaGroup {
  const LocalMediaGroup({required this.films, required this.entries, this.label});
  final bool films;

  /// A show's name; null for the films.
  final String? label;
  final List<LocalMediaEntry> entries;
}

/// The files as the page lists them, worked out again only when the files or
/// the account change.
final localMediaGroupsProvider = Provider.autoDispose<List<LocalMediaGroup>>((ref) {
  final entries = ref.watch(localMediaProvider.select((state) => state.entries));
  return groupLocalEntries(entries, ref.watch(userProvider.select((user) => user?.id)));
});

/// Whether the file at a path is there. Asked without holding up the page: a
/// disk that is asleep or a share that is gone takes seconds to answer.
/// Asked again on each visit, and after each scan.
final localFileExistsProvider = FutureProvider.autoDispose.family<bool, String>((ref, path) async {
  ref.watch(localMediaProvider.select((state) => state.scanning));
  try {
    return await File(path).exists();
  } on FileSystemException {
    return false;
  }
});

/// The films first, by title, then each show with its episodes in order.
List<LocalMediaGroup> groupLocalEntries(List<LocalMediaEntry> entries, String? userId) {
  final films = <LocalMediaEntry>[];
  final shows = <String, List<LocalMediaEntry>>{};
  final showNames = <String, String>{};
  for (final entry in entries) {
    final match = entry.matchFor(userId);
    final parsed = entry.parsed;
    if (!(match?.isEpisode ?? parsed.isEpisode)) {
      films.add(entry);
      continue;
    }
    final name = match?.seriesName ?? (parsed.title.isEmpty ? entry.fileName : parsed.title);
    final key = match?.seriesId ?? normaliseTitle(name);
    shows.putIfAbsent(key, () => []).add(entry);
    showNames.putIfAbsent(key, () => name);
  }
  // Each title once, not on both sides of every comparison.
  final byTitle = [for (final film in films) (title: localTitle(film, film.matchFor(userId)).toLowerCase(), film: film)]
    ..sort((a, b) => a.title.compareTo(b.title));
  final groups = <LocalMediaGroup>[
    if (films.isNotEmpty) LocalMediaGroup(films: true, entries: [for (final entry in byTitle) entry.film]),
  ];
  final keys = shows.keys.sorted((a, b) => showNames[a]!.toLowerCase().compareTo(showNames[b]!.toLowerCase()));
  for (final key in keys) {
    final episodes = shows[key]!;
    groups.add(LocalMediaGroup(
      films: false,
      label: showNames[key],
      entries: localEpisodeQueue(episodes.first, episodes, userId),
    ));
  }
  return groups;
}

/// A local file's name on its row: the film's, or the episode's numbers and
/// name.
String localTitle(LocalMediaEntry entry, LocalMediaMatch? match) {
  final parsed = entry.parsed;
  if (match?.isEpisode ?? parsed.isEpisode) {
    final season = match?.season ?? parsed.season;
    final episode = match?.episode ?? parsed.episode;
    final numbers = [
      if (season != null) 'S${season.toString().padLeft(2, '0')}',
      if (episode != null) 'E${episode.toString().padLeft(2, '0')}',
    ].join();
    final name = match?.name ?? parsed.episodeTitle;
    return [if (numbers.isNotEmpty) numbers, ?name].join('  ·  ');
  }
  final name = match?.name ?? (parsed.title.isEmpty ? p.basenameWithoutExtension(entry.path) : parsed.title);
  final year = match?.year ?? parsed.year;
  return year == null ? name : '$name ($year)';
}

class LocalMediaRow extends ConsumerWidget {
  const LocalMediaRow({required this.entry, super.key});

  final LocalMediaEntry entry;

  Future<void> _openMenu(BuildContext context, WidgetRef ref) async {
    final userId = ref.read(userProvider)?.id;
    final match = entry.matchFor(userId);
    final localized = context.localized;
    final needsAccess = ref.read(localMediaProvider).needsAccess(entry);
    await showItemActionsSheet(context, ref, localItemFor(entry, match), actions: [
      if (needsAccess)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.unlock),
          label: Text(localized.localFilesGiveAccess),
          action: () => regrantLocalEntry(context, ref, entry),
        ),
      ItemActionButton(
        icon: const ChudderPlayIcon(),
        label: Text(localized.playLabel),
        action: () => playLocalMedia(context, ref, entry),
      ),
      if (entry.resume.position > Duration.zero)
        ItemActionButton(
          icon: const Icon(IconsaxPlusLinear.refresh),
          label: Text(localized.restart),
          action: () => playLocalMedia(context, ref, entry, fromStart: true),
        ),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.edit_2),
        label: Text(localized.localFilesFixMatch),
        action: () => showLocalMatchDialog(context, entry),
      ),
      ItemActionDivider(),
      ItemActionButton(
        icon: const Icon(IconsaxPlusLinear.trash),
        label: Text(localized.localFilesRemove),
        danger: true,
        action: () => ref.read(localMediaProvider.notifier).remove(entry.id),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final localized = context.localized;
    final userId = ref.watch(userProvider.select((user) => user?.id));
    final match = entry.matchFor(userId);
    final matching = ref.watch(localMediaProvider.select((state) => state.matching.contains(entry.id)));
    // Out of reach rather than gone: picking it again lets the app back in.
    final needsAccess = ref.watch(localMediaProvider.select((state) => state.needsAccess(entry)));
    // Taken to be there until the disk has answered.
    final exists = needsAccess || (ref.watch(localFileExistsProvider(entry.path)).value ?? true);
    final image = match?.imageUrl;

    final source = needsAccess
        ? localized.localFilesNeedsAccess
        : !exists
        ? localized.localFilesMissing
        : switch (match?.source) {
            LocalMatchSource.library when match?.itemId != null => localized.localFilesInLibrary,
            LocalMatchSource.library => localized.localFilesShowInLibrary,
            LocalMatchSource.remote => match?.providerName != null
                ? localized.localFilesFromProvider(match!.providerName!)
                : localized.localFilesLookedUp,
            _ => localized.localFilesNotMatched,
          };
    final details = [
      source,
      if (entry.subtitles.isNotEmpty) localized.localFilesSubtitles(entry.subtitles.length),
      if ((entry.size ?? 0) > 0) entry.size!.byteFormat,
    ].nonNulls.join('  ·  ');
    final progress = entry.resume.progress / 100;

    // The row plays (Enter, a click); its menu is the button beside it, so a
    // remote reaches it by going right.
    final row = FocusButton(
      autoFocus: FocusProvider.autoFocusOf(context) && AdaptiveLayout.inputDeviceOf(context) == InputDevice.dPad,
      onTap: needsAccess
          ? () => regrantLocalEntry(context, ref, entry)
          : exists
          ? () => playLocalMedia(context, ref, entry)
          : null,
      onLongPress: () => _openMenu(context, ref),
      onSecondaryTapDown: (_) => _openMenu(context, ref),
      borderRadius: FladderTheme.smallShape.borderRadius,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          spacing: 14,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: ClipRRect(
                borderRadius: FladderTheme.smallShape.borderRadius,
                child: image == null
                    ? ColoredBox(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: Icon(IconsaxPlusLinear.video, color: theme.colorScheme.onSurfaceVariant),
                      )
                    : FladderImage(image: ImageData(path: image, key: image), decodeHeight: 240),
              ),
            ),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    localTitle(entry, match),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: exists && !needsAccess ? null : theme.colorScheme.error,
                    ),
                  ),
                  Text(
                    entry.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 24),
                    child: progress > 0
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(value: progress.clamp(0.0, 1.0), minHeight: 3),
                          )
                        : const SizedBox(height: 3),
                  ),
                ],
              ),
            ),
            if (matching) const SizedBox.square(dimension: 22, child: LookSpinner()),
          ],
        ),
      ),
    );
    return Row(
      spacing: 4,
      children: [
        Expanded(child: row),
        LookIconButton(
          tooltip: localized.moreOptions,
          onTap: () => _openMenu(context, ref),
          icon: const Icon(IconsaxPlusLinear.more),
        ),
      ],
    );
  }
}

class _FolderRow extends ConsumerWidget {
  const _FolderRow({required this.folder});

  final String folder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final count = ref.watch(localMediaProvider.select((state) => state.entries.where((e) => e.folder == folder).length));
    final problem = ref.watch(localMediaProvider.select((state) => state.folderProblems[folder]));
    final scanning = ref.watch(localMediaProvider.select((state) => state.scanning));
    final localized = context.localized;
    final problemText = switch (problem) {
      LocalReadFailure.noAccess => localized.localFilesFolderNoAccess,
      LocalReadFailure.missing => localized.localFilesFolderMissing,
      LocalReadFailure.failed => localized.localFilesFolderUnreadable,
      null => null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        spacing: 12,
        children: [
          Icon(
            problem == null ? IconsaxPlusLinear.folder_2 : IconsaxPlusLinear.folder_cross,
            color: problem == null ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                Text(
                  localized.localFilesAdded(count),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                if (problemText != null)
                  Text(problemText, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              ],
            ),
          ),
          // Picked again, the folder is read through a bookmark from then on.
          if (problem == LocalReadFailure.noAccess)
            LookButton(
              key: ValueKey('give-access-$folder'),
              role: LookRole.primary,
              icon: const Icon(IconsaxPlusLinear.unlock),
              onTap: scanning ? null : () => regrantLocalFolder(context, ref, folder),
              child: Text(localized.localFilesGiveAccess),
            ),
          LookIconButton(
            tooltip: context.localized.localFilesRemoveFolder(p.basename(folder)),
            onTap: () => ref.read(localMediaProvider.notifier).removeFolder(folder),
            icon: const Icon(IconsaxPlusLinear.trash),
          ),
        ],
      ),
    );
  }
}

class _LocalMediaEmpty extends StatelessWidget {
  const _LocalMediaEmpty();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return EmptyState(
      icon: IconsaxPlusLinear.video_square,
      title: context.localized.localFilesEmptyTitle,
      hint: context.localized.localFilesEmptyDesc,
      footer: defaultTargetPlatform == TargetPlatform.android
          ? Text(
              context.localized.localFilesAndroidHint,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            )
          : null,
    );
  }
}
