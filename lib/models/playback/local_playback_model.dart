import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart' as mpv;
import 'package:path/path.dart' as p;

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart' as dto;
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/models/items/media_segments_model.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/local_media/local_media_entry.dart';
import 'package:chudder/models/local_media/local_media_name_parser.dart';
import 'package:chudder/models/playback/offline_playback_model.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/playback_queue_state.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/local_media_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/util/duration_extensions.dart';
import 'package:chudder/util/local_file_access.dart';
import 'package:chudder/util/subtitle_track_selection.dart';
import 'package:chudder/wrappers/media_control_wrapper.dart';
import 'package:chudder/wrappers/players/lib_mpv.dart';

final _log = Logger('LocalMedia');

/// Subtitle files next to the video are numbered from here, out of the way
/// of the tracks inside it.
const localSidecarIndexBase = 1000;

/// Subtitle tracks inside the file are numbered from here; audio from 0.
const localEmbeddedSubtitleIndexBase = 100;

/// A video file on this device, played through the downloads' player path:
/// it is an [OfflinePlaybackModel], so everything that leaves a downloaded
/// file alone (no server reloads, quality choices or subtitle searches, a
/// subtitle on disk that can be timed) does the same here.
///
/// What it adds: the tracks are what mpv finds in the file - no server ever
/// described it - and the place in it is kept on this device, and on the
/// server too when the file is an item of the user's library.
class LocalPlaybackModel extends OfflinePlaybackModel {
  LocalPlaybackModel({
    required this.entry,
    required super.item,
    required super.media,
    required super.syncedItem,
    this.libraryItemId,
    this.localQueue = const {},
    this.access,
    super.mediaStreams,
    super.queue,
    super.playbackQueue,
    super.queueSource,
  });

  final LocalMediaEntry entry;

  /// The library item the file was matched to, whose progress is the
  /// server's to keep as well.
  final String? libraryItemId;

  /// The files the queue's items stand for, by item id.
  final Map<String, String> localQueue;

  /// The file opened for reading for this playback (see LocalFileAccess),
  /// let go of when it stops. Shared by every copy of the model.
  final LocalFileGrant? access;

  @override
  List<Chapter>? get chapters => const [];

  /// Inside the file first, then the files beside it.
  @override
  List<SubStreamModel> get subStreams => [
        SubStreamModel.no(),
        ...?mediaStreams?.subStreams,
        ...sidecarSubtitleStreams(entry.subtitles),
      ];

  /// Before mpv has read the file there is one stand-in track - mpv's first,
  /// whatever it is - rather than none: an empty list is read as "audio off".
  @override
  List<AudioStreamModel> get audioStreams {
    final streams = mediaStreams?.audioStreams ?? const <AudioStreamModel>[];
    return [AudioStreamModel.no(), if (streams.isEmpty) localFirstAudioTrack() else ...streams];
  }

  @override
  Future<Duration>? startDuration() async => item.userData.played ? Duration.zero : item.userData.playBackPosition;

  @override
  Future<PlaybackModel?> playbackStarted(Duration position, Ref ref) async => null;

  @override
  Future<PlaybackModel?> updatePlaybackPosition(Duration position, bool isPlaying, Ref ref) async {
    final duration = ref.read(mediaPlaybackProvider).duration;
    _keepLocally(ref, position, duration);
    final itemId = libraryItemId;
    if (itemId == null) return null;
    // Every half minute while it plays, and at every pause: enough for the
    // place to be there on another device, without a request per tick.
    final last = _lastServerReport[itemId];
    final now = DateTime.now();
    if (isPlaying && last != null && now.difference(last) < const Duration(seconds: 30)) return null;
    _lastServerReport[itemId] = now;
    await _reportToServer(ref, itemId, position, duration, finished: false);
    return null;
  }

  @override
  Future<PlaybackModel?> playbackStopped(Duration position, Duration? totalDuration, Ref ref) async {
    // A second later than the player stopped reading it, as stops are
    // reported (see MediaControlsWrapper).
    unawaited(access?.release());
    // A file that never opened has no length and stood nowhere: closing its
    // error is no reason to forget where it was left. The player's own
    // length only; the provider's can still be the last film's.
    if ((totalDuration ?? Duration.zero) <= Duration.zero && position <= Duration.zero) return null;
    final duration = totalDuration ?? ref.read(mediaPlaybackProvider).duration;
    final stopAt = resolvedStopPosition(position, duration);
    _keepLocally(ref, stopAt, duration);
    final itemId = libraryItemId;
    if (itemId != null) {
      _lastServerReport.remove(itemId);
      await _reportToServer(ref, itemId, stopAt, duration, finished: true);
    }
    return null;
  }

  void _keepLocally(Ref ref, Duration position, Duration duration) {
    final known = duration > Duration.zero ? duration : null;
    final played = known != null && (UserData.isPlayed(position, known) ?? false);
    ref.read(localMediaProvider.notifier).updateResume(
          entry.id,
          LocalResume(
            position: played ? Duration.zero : position,
            duration: known ?? entry.resume.duration,
            played: played || (entry.resume.played && position < const Duration(minutes: 1)),
            lastPlayed: DateTime.now(),
          ),
        );
  }

  /// The place in the film, written to the library item's user data rather
  /// than reported as a playback session: the server never served this
  /// file, so there is no play session to report into, and a session would
  /// show the server streaming something it is not.
  Future<void> _reportToServer(Ref ref, String itemId, Duration position, Duration duration,
      {required bool finished}) async {
    try {
      final played = duration > Duration.zero && (UserData.isPlayed(position, duration) ?? false);
      if (played) {
        if (finished) await ref.read(userProvider.notifier).markAsPlayed(true, itemId);
        return;
      }
      await ref.read(jellyApiProvider).userItemsItemIdUserDataPost(
            itemId: itemId,
            body: item.userData.copyWith(
              playbackPositionTicks: position.toRuntimeTicks,
              played: false,
              lastPlayed: DateTime.now().toUtc(),
            ),
          );
    } catch (error) {
      _log.info('Progress for $itemId was kept on this device only: $error');
    }
  }

  static final Map<String, DateTime> _lastServerReport = {};

  @override
  LocalPlaybackModel? updateUserData(UserData userData) => copyWith(item: item.copyWith(userData: userData));

  @override
  LocalPlaybackModel updatePlaybackQueue(PlaybackQueueState newQueue) => copyWith(playbackQueue: newQueue);

  @override
  Future<LocalPlaybackModel> setSubtitle(SubStreamModel? model, MediaControlsWrapper player) async {
    final newIndex = await player.setSubtitleTrack(model, this);
    return copyWith(mediaStreams: () => _streamsWith(subtitle: newIndex));
  }

  @override
  Future<LocalPlaybackModel>? setAudio(AudioStreamModel? model, MediaControlsWrapper player) async {
    final newIndex = await player.setAudioTrack(model, this);
    return copyWith(mediaStreams: () => _streamsWith(audio: newIndex));
  }

  MediaStreamsModel _streamsWith({int? audio, int? subtitle}) {
    final current = mediaStreams;
    return MediaStreamsModel(
      versionStreams: current?.versionStreams ?? const [],
      defaultAudioStreamIndex: audio ?? current?.defaultAudioStreamIndex,
      defaultSubStreamIndex: subtitle ?? current?.defaultSubStreamIndex,
    );
  }

  @override
  String toString() => 'LocalPlaybackModel(${entry.path}, item: ${item.name}, library: $libraryItemId)';

  @override
  LocalPlaybackModel copyWith({
    ItemBaseModel? item,
    ValueGetter<Media?>? media,
    SyncedItem? syncedItem,
    ValueGetter<MediaStreamsModel?>? mediaStreams,
    ValueGetter<MediaSegmentsModel?>? mediaSegments,
    ValueGetter<TrickPlayModel?>? trickPlay,
    List<ItemBaseModel>? queue,
    PlaybackQueueState? playbackQueue,
    PlaybackQueueSource? queueSource,
    List<SyncedItem>? syncedQueue,
  }) {
    return LocalPlaybackModel(
      entry: entry,
      libraryItemId: libraryItemId,
      localQueue: localQueue,
      access: access,
      item: item ?? this.item,
      media: media != null ? media() : this.media,
      syncedItem: syncedItem ?? this.syncedItem,
      mediaStreams: mediaStreams != null ? mediaStreams() : this.mediaStreams,
      queue: queue ?? this.queue,
      playbackQueue: playbackQueue ?? this.playbackQueue,
      queueSource: queueSource ?? this.queueSource,
    );
  }
}

/// mpv's first audio track, before the file's own list is known.
AudioStreamModel localFirstAudioTrack() => AudioStreamModel(
      displayTitle: '',
      name: '',
      codec: '',
      isDefault: true,
      isExternal: false,
      index: 0,
      language: '',
      channelLayout: '',
      sampleRate: null,
      channels: null,
      bitRate: null,
      bitDepth: null,
      profile: null,
      spatialFormat: null,
    );

/// The subtitle files beside the video as the player's subtitle streams: a
/// file to load, which the subtitle timing can also read.
List<SubStreamModel> sidecarSubtitleStreams(List<LocalSubtitle> subtitles) => subtitles.mapIndexed((index, sub) {
      final language = sub.language ?? '';
      final flags = [if (sub.forced) 'Forced', if (sub.hearingImpaired) 'SDH'];
      final label = [
        if (language.isNotEmpty) language.toUpperCase() else p.basenameWithoutExtension(sub.path),
        ...flags,
        sub.extension.toUpperCase(),
      ].join(' - ');
      return SubStreamModel(
        name: sub.fileName,
        id: 'sidecar-$index',
        title: sub.fileName,
        displayTitle: label,
        language: language,
        url: sub.path,
        path: sub.path,
        codec: sub.codec,
        isDefault: false,
        isExternal: true,
        index: localSidecarIndexBase + index,
        supportsExternalStream: true,
      );
    }).toList();

/// What mpv read from a file, as the app's stream lists. mpv's own pseudo
/// tracks ("auto", "no") are skipped, and so are subtitle files mpv loaded by
/// itself that are already offered as [sidecars].
MediaStreamsModel localStreamsFromTracks({
  required String fileName,
  required List<mpv.AudioTrack> audio,
  required List<mpv.SubtitleTrack> subtitles,
  Size? videoSize,
  String? selectedAudioId,
  List<LocalSubtitle> sidecars = const [],
  int? selectedSubtitleIndex,
}) {
  bool real(String id) => id != 'auto' && id != 'no';
  final sidecarNames = {for (final sub in sidecars) sub.fileName.toLowerCase()};

  final audioTracks = audio.where((track) => real(track.id) && !track.uri).toList();
  final audioStreams = audioTracks.mapIndexed((index, track) {
    final channels = track.audiochannels ?? track.channelscount;
    final label = [
      if ((track.title ?? '').isNotEmpty) track.title!,
      if ((track.language ?? '').isNotEmpty) track.language!.toUpperCase(),
      if ((track.codec ?? '').isNotEmpty) track.codec!.toUpperCase(),
      if (channels != null) _channelLabel(channels),
    ];
    return AudioStreamModel(
      displayTitle: label.isEmpty ? 'Track ${index + 1}' : label.join(' - '),
      name: track.title ?? '',
      codec: track.codec ?? '',
      isDefault: track.isDefault ?? false,
      isExternal: false,
      index: index,
      language: track.language ?? '',
      channelLayout: track.channels ?? '',
      sampleRate: track.samplerate,
      channels: channels,
      bitRate: track.bitrate,
      bitDepth: null,
      profile: null,
      spatialFormat: null,
    );
  }).toList();

  final subtitleTracks = subtitles
      .where((track) => real(track.id) && !track.uri && !track.data)
      .where((track) => !sidecarNames.contains((track.title ?? '').toLowerCase()))
      .toList();
  final ownTracks = withoutLoadedSubtitles(subtitleTracks, (track) => track.title);
  final subStreams = ownTracks.mapIndexed((index, track) {
    final label = [
      if ((track.title ?? '').isNotEmpty) track.title!,
      if ((track.language ?? '').isNotEmpty) track.language!.toUpperCase(),
      if ((track.codec ?? '').isNotEmpty) track.codec!.toUpperCase(),
    ];
    return SubStreamModel(
      name: track.title ?? '',
      id: 'embedded-$index',
      title: track.title ?? '',
      displayTitle: label.isEmpty ? 'Track ${index + 1}' : label.join(' - '),
      language: track.language ?? '',
      codec: track.codec ?? '',
      isDefault: track.isDefault ?? false,
      isExternal: false,
      index: localEmbeddedSubtitleIndexBase + index,
    );
  }).toList();

  final selectedAudio = audioTracks.indexWhere((track) => track.id == selectedAudioId);
  final size = videoSize;
  return MediaStreamsModel(
    defaultAudioStreamIndex: selectedAudio >= 0 ? selectedAudio : (audioStreams.isEmpty ? null : 0),
    defaultSubStreamIndex: selectedSubtitleIndex ?? -1,
    versionStreams: [
      VersionStreamModel(
        name: fileName,
        index: 0,
        defaultAudioStreamIndex: selectedAudio >= 0 ? selectedAudio : null,
        defaultSubStreamIndex: selectedSubtitleIndex ?? -1,
        videoStreams: [
          if (size != null && size.width > 0)
            VideoStreamModel(
              name: '',
              codec: '',
              isDefault: true,
              isExternal: false,
              index: 0,
              videoDoViTitle: null,
              videoRangeType: null,
              bitRate: null,
              width: size.width.round(),
              height: size.height.round(),
              frameRate: 24,
            ),
        ],
        audioStreams: audioStreams,
        subStreams: subStreams,
      ),
    ],
  );
}

String _channelLabel(int channels) => switch (channels) {
      1 => 'Mono',
      2 => 'Stereo',
      6 => '5.1',
      8 => '7.1',
      _ => '$channels ch',
    };

/// The item a local file shows as: the library item when there is one (with
/// its own user data, which carries the resume point), else one made from the
/// match or the file's name, with the place kept on this device.
ItemBaseModel localItemFor(LocalMediaEntry entry, LocalMediaMatch? match, {ItemBaseModel? libraryItem}) {
  if (libraryItem != null) return libraryItem;
  final parsed = entry.parsed;
  final isEpisode = match?.isEpisode ?? parsed.isEpisode;
  final title = parsed.title.isNotEmpty ? parsed.title : p.basenameWithoutExtension(entry.fileName);
  final resume = entry.resume;
  final runTime = resume.duration;
  final season = match?.season ?? parsed.season;
  final episode = match?.episode ?? parsed.episode;
  final name = isEpisode
      ? (match?.name ?? parsed.episodeTitle ?? _episodeLabel(season, episode))
      : (match?.name ?? title);
  final item = dto.BaseItemDto(
    id: match?.itemId ?? entry.id,
    name: name,
    type: isEpisode ? dto.BaseItemKind.episode : dto.BaseItemKind.movie,
    seriesName: isEpisode ? (match?.seriesName ?? title) : null,
    seriesId: match?.seriesId,
    parentIndexNumber: isEpisode ? (season ?? 1) : null,
    indexNumber: isEpisode ? episode : null,
    productionYear: match?.year ?? parsed.year,
    overview: match?.overview,
    runTimeTicks: runTime?.toRuntimeTicks,
    path: entry.path,
    userData: dto.UserItemDataDto(
      playbackPositionTicks: resume.position.toRuntimeTicks,
      played: resume.played,
      playedPercentage: resume.progress,
      lastPlayedDate: resume.lastPlayed,
      isFavorite: false,
      playCount: resume.played ? 1 : 0,
      key: entry.id,
      itemId: entry.id,
    ),
  );
  final model = ItemBaseModel.fromBaseDto(item, null);
  final poster = match?.imageUrl;
  final backdrop = match?.backdropUrl;
  return model.copyWith(
    overview: model.overview.copyWith(runTime: runTime),
    images: poster == null && backdrop == null
        ? null
        : ImagesData(
            primary: poster == null ? null : ImageData(path: poster, key: poster),
            backDrop: backdrop == null ? null : [ImageData(path: backdrop, key: backdrop)],
          ),
  );
}

String _episodeLabel(int? season, int? episode) =>
    [if (season != null) 'S${season.toString().padLeft(2, '0')}', if (episode != null) 'E${episode.toString().padLeft(2, '0')}']
        .join();

/// The other episodes of the same show among [entries], in order, for the
/// player to go on with. A film plays on its own.
List<LocalMediaEntry> localEpisodeQueue(LocalMediaEntry entry, List<LocalMediaEntry> entries, String? userId) {
  final parsed = entry.parsed;
  final match = entry.matchFor(userId);
  final isEpisode = match?.isEpisode ?? parsed.isEpisode;
  if (!isEpisode) return [entry];
  String showOf(LocalMediaEntry other) {
    final otherMatch = other.matchFor(userId);
    return otherMatch?.seriesId ?? normaliseTitle(otherMatch?.seriesName ?? other.parsed.title);
  }

  final show = showOf(entry);
  final siblings = entries.where((other) {
    final otherMatch = other.matchFor(userId);
    return (otherMatch?.isEpisode ?? other.parsed.isEpisode) && showOf(other) == show;
  }).toList();
  int seasonOf(LocalMediaEntry e) => e.matchFor(userId)?.season ?? e.parsed.season ?? 1;
  int episodeOf(LocalMediaEntry e) => e.matchFor(userId)?.episode ?? e.parsed.episode ?? 0;
  siblings.sort((a, b) {
    final bySeason = seasonOf(a).compareTo(seasonOf(b));
    if (bySeason != 0) return bySeason;
    final byEpisode = episodeOf(a).compareTo(episodeOf(b));
    return byEpisode != 0 ? byEpisode : a.path.compareTo(b.path);
  });
  return siblings.isEmpty ? [entry] : siblings;
}

final localPlaybackHelper = Provider<LocalPlaybackHelper>((ref) => LocalPlaybackHelper(ref));

/// Builds and fills in the models local files play with.
class LocalPlaybackHelper {
  const LocalPlaybackHelper(this.ref);

  final Ref ref;

  /// The model for playing [entry]: the library item fetched afresh when the
  /// file is one (for its artwork and its resume point on the server), the
  /// files of the same show as the queue. The file is opened for reading
  /// (see LocalFileAccess) until the model's playback stops, or [release]
  /// when it is not played after all.
  Future<LocalPlaybackModel> build(LocalMediaEntry entry, {PlaybackModel? oldModel}) async {
    final userId = ref.read(userProvider)?.id;
    final match = entry.matchFor(userId);
    final entries = ref.read(localMediaProvider).entries;

    ItemBaseModel? libraryItem;
    final libraryId = match?.isLibraryItem == true ? match!.itemId : null;
    if (libraryId != null) {
      try {
        final response = await ref.read(jellyApiProvider).usersUserIdItemsItemIdGet(itemId: libraryId);
        final fetched = response.body;
        if (fetched != null && fetched.id == libraryId) libraryItem = fetched;
      } catch (error) {
        _log.info('The library item $libraryId could not be fetched; playing from what is kept: $error');
      }
    }
    var item = localItemFor(entry, match, libraryItem: libraryItem);
    // The server knows nothing of a place reached here while it was out of
    // reach: the later of the two is where to go on from.
    if (libraryItem != null) {
      final local = entry.resume;
      final serverLast = libraryItem.userData.lastPlayed;
      final localLast = local.lastPlayed;
      if (localLast != null && (serverLast == null || localLast.isAfter(serverLast))) {
        item = item.copyWith(
          userData: item.userData.copyWith(
            playbackPositionTicks: local.position.toRuntimeTicks,
            played: local.played,
            lastPlayed: localLast,
          ),
        );
      }
    }

    // A file played without being added (a content address another app
    // lent) plays on its own: the library's episodes are not its show's.
    final listed = entries.any((other) => other.id == entry.id);
    final siblings = listed ? localEpisodeQueue(entry, entries, userId) : [entry];
    final queue = <ItemBaseModel>[];
    final localQueue = <String, String>{};
    for (final sibling in siblings) {
      final siblingItem = sibling.id == entry.id ? item : localItemFor(sibling, sibling.matchFor(userId));
      queue.add(siblingItem);
      localQueue[siblingItem.id] = sibling.path;
    }

    final access = await ref.read(localMediaProvider.notifier).openForReading(entry);
    return LocalPlaybackModel(
      entry: entry,
      item: item,
      libraryItemId: libraryId,
      media: Media(url: access.path),
      syncedItem: SyncedItem(
        id: entry.id,
        userId: userId ?? '',
        path: p.dirname(access.path),
        videoFileName: p.basename(access.path),
        fileSize: entry.size,
      ),
      queue: queue,
      localQueue: localQueue,
      access: access,
      queueSource: oldModel?.queueSource,
    );
  }

  /// Lets go of a [model] built but not played.
  Future<void> release(LocalPlaybackModel model) async => model.access?.release();

  /// Why the file [model] plays cannot be read; null when it can.
  /// A content address is the system's to open, on mpv's side (see
  /// media_kit's AndroidContentUriProvider): nothing to look at here.
  Future<LocalReadFailure?> readFailure(LocalPlaybackModel model) async {
    final location = model.media?.url ?? model.entry.path;
    if (isContentUriLocation(location)) return null;
    return ref.read(localFileAccessProvider).probeFile(location);
  }

  /// The model for the queue's [item] after [current]: the next episode
  /// from the same folder, never the server's stream of it.
  Future<LocalPlaybackModel?> sibling(LocalPlaybackModel current, ItemBaseModel item) async {
    final path = current.localQueue[item.id];
    if (path == null) return null;
    final entry = ref.read(localMediaProvider).entries.firstWhereOrNull((entry) => entry.path == path);
    if (entry == null) return null;
    final model = await build(entry, oldModel: current);
    if (await readFailure(model) == null) return model;
    await release(model);
    return null;
  }

  /// Once mpv has read the file playing for [model], the model takes the
  /// file's own audio and subtitle tracks, so the pickers list them, and its
  /// picture's size.
  ///
  /// The size goes in the moment mpv knows it: until the model has a video
  /// stream it reads as something without a picture, which minimizes to the
  /// bar instead of the floating window. It used to wait for the tracks, and
  /// a file with no audio or subtitle track of its own waited out the whole
  /// wait - eight seconds of a film minimizing to the bar.
  Future<void> fillTracks(LocalPlaybackModel model) async {
    final player = ref.read(videoPlayerProvider);
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    Size? shownSize() => player.shownVideoSize?.value;
    var sized = false;
    while (DateTime.now().isBefore(deadline)) {
      final mpvPlayer = player.libMpv;
      if (!sized && mpvPlayer != null && shownSize() != null) {
        if (!_publishStreams(model, mpvPlayer, shownSize())) return;
        sized = true;
      }
      final audioCount = mpvPlayer?.audioTracks.length ?? 0;
      final subCount = mpvPlayer?.subTracks.length ?? 0;
      // mpv lists "auto" and "no" first: anything past them is the file's.
      if (audioCount > 2 || subCount > 2) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final mpvPlayer = player.libMpv;
    if (mpvPlayer == null) return;
    // A little longer for the subtitle list, which can come after the audio.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!_publishStreams(model, mpvPlayer, shownSize()) || shownSize() != null) return;
    // Tracks before the first picture: the size still goes in when it comes.
    while (shownSize() == null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (shownSize() != null) _publishStreams(model, mpvPlayer, shownSize());
  }

  /// The file's tracks and picture size into [model], if it is still the
  /// one playing; false when it is not.
  bool _publishStreams(LocalPlaybackModel model, LibMPV mpvPlayer, Size? videoSize) {
    final current = ref.read(playBackModel);
    if (current is! LocalPlaybackModel || current.entry.id != model.entry.id) return false;
    final streams = localStreamsFromTracks(
      fileName: model.entry.fileName,
      audio: mpvPlayer.audioTracks,
      subtitles: mpvPlayer.subTracks,
      videoSize: videoSize,
      selectedAudioId: mpvPlayer.audioTrack.id,
      sidecars: model.entry.subtitles,
      selectedSubtitleIndex: current.mediaStreams?.defaultSubStreamIndex,
    );
    ref.read(playBackModel.notifier).update((state) {
      if (state is! LocalPlaybackModel || state.entry.id != model.entry.id) return state;
      return state.copyWith(mediaStreams: () => streams);
    });
    return true;
  }
}
