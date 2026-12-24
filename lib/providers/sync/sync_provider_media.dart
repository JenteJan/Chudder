import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/items/chapters_model.dart';
import 'package:chudder/models/items/images_models.dart';
import 'package:chudder/models/items/media_streams_model.dart';
import 'package:chudder/models/items/trick_play_model.dart';
import 'package:chudder/models/syncing/sync_item.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/sync/fetch_queue.dart';
import 'package:chudder/providers/sync_provider.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/util/string_extensions.dart';

/// How many files of one download are fetched at the same time.
const _filesAtOnce = 4;

const primaryFileName = "primary.jpg";
const thumbFileName = "thumb.jpg";
const logoFileName = "logo.jpg";
String backdropFileName(ImageData backdrop) => "backdrop-${backdrop.key}.jpg";

extension SyncMediaHelpers on SyncNotifier {
  /// [url], as it was stored with a download, on the server's address and with
  /// the sign-in of now: what waited for Wi-Fi may be fetched days later.
  Uri currentServerUrl(String url) {
    final at = url.indexOf(RegExp(r'/(Videos|Items|Audio)/[0-9a-f-]{32,36}/', caseSensitive: false));
    if (at < 0) return Uri.parse(url);
    final stored = Uri.parse(url.substring(at));
    bool isKey(String name) => const {'api_key', 'apikey'}.contains(name.toLowerCase());
    final current = buildServerUrl(
      ref,
      pathSegments: stored.pathSegments,
      queryParameters: {
        for (final entry in stored.queryParameters.entries)
          if (!isKey(entry.key)) entry.key: entry.value,
        if (stored.queryParameters.keys.any(isKey)) ...authQueryParameters(ref.read(userProvider)?.credentials.token),
      },
    );
    return Uri.parse(current.isEmpty ? url : current);
  }

  /// Fetches the subtitles of [item] that still have the server's address:
  /// the files of their own first, then the text tracks inside the video, and
  /// the picture tracks, which are large, last. [onSaved] gets the list as it
  /// is then, each time some have come in.
  ///
  /// The first of a kind goes alone. Asked for a track inside the video, the
  /// server reads the whole file to extract all of them, and asked for several
  /// at once some do that several times over.
  Future<FetchOutcome> fetchSubtitles(
    SyncedItem item,
    FetchRun run,
    Future<void> Function(List<SubStreamModel> subtitles) onSaved,
  ) async {
    final subtitles = [...item.subtitles];
    // Track titles and languages come from the server (an embedded track can
    // be titled "..\..\x"); keep the file in the folder.
    final names = distinctFileNames(subtitles.map(
      (sub) => '${"${sub.displayTitle}.${sub.language}".sanitizedFileName}.${subtitleExtension(sub.codec)}',
    ));
    final waiting = [
      for (final (index, sub) in subtitles.indexed)
        if ((sub.isExternal || sub.supportsExternalStream) && (sub.url?.startsWith('http') ?? false)) index,
    ];
    if (waiting.isEmpty) return FetchOutcome.saved;
    await item.directory.create(recursive: true);

    bool isPicture(int index) => subtitleExtension(subtitles[index].codec) == 'sup';
    // Judged before any is saved: a saved one counts as external.
    final files = waiting.where((index) => subtitles[index].isExternal).toList();
    final inside = waiting.where((index) => !subtitles[index].isExternal && !isPicture(index)).toList();
    final pictures = waiting.where((index) => !subtitles[index].isExternal && isPicture(index)).toList();

    var worst = FetchOutcome.saved;
    Future<void> fetch(int index) async {
      final sub = subtitles[index];
      final file = File(path.joinAll([item.directory.path, names[index]]));
      final outcome = await fetchToFile(
        filesClient,
        currentServerUrl(sub.url!),
        file,
        run: run,
        answerWithin: const Duration(minutes: 10),
      );
      if (outcome == FetchOutcome.saved) {
        subtitles[index] = sub.copyWith(url: () => file.path, isExternal: true);
        if (pictures.contains(index)) await onSaved([...subtitles]);
      }
      // The server listed the track, so not having it is a failure too.
      worst = worst.worst(outcome == FetchOutcome.absent ? FetchOutcome.refused : outcome);
    }

    for (final kind in [files, inside, pictures]) {
      if (kind.isEmpty) continue;
      await fetch(kind.first);
      await forEachAtOnce(kind.skip(1), _filesAtOnce, fetch);
      if (kind != pictures) await onSaved([...subtitles]);
    }
    return worst;
  }

  // Map codec to subtitle file extension, defaulting to .srt if unknown
  String subtitleExtension(String codec) {
    return switch (codec.toLowerCase()) {
      'ass' => 'ass',
      'ssa' => 'ssa',
      'subrip' || 'srt' => 'srt',
      'webvtt' || 'vtt' => 'vtt',
      'sub' || 'microdvd' => 'sub',
      'pgs' || 'pgssub' => 'sup',
      _ => 'srt',
    };
  }

  /// The trick play tiles of [item]. The place of a tile in the list says
  /// which part of the film it shows, so one that could not be had keeps its
  /// place.
  Future<({TrickPlayModel? trickPlay, FetchOutcome outcome})> fetchTrickPlay(
    SyncedItem item,
    ItemBaseModel model,
    FetchRun run,
  ) async {
    if (model.overview.trickPlayInfo?.isNotEmpty != true) return (trickPlay: null, outcome: FetchOutcome.absent);
    // Kept for later, on whatever this device is then: the largest size, not
    // one picked for the memory free at the moment of the download.
    final response = await api.getTrickPlay(item: model, ref: ref, smallest: false);
    // Null for an error of any kind, so not asked for ever.
    if (response == null) return (trickPlay: null, outcome: FetchOutcome.refused);
    if (!response.isSuccessful) return (trickPlay: null, outcome: FetchOutcome.ofStatus(response.statusCode));

    final tiles = response.body?.images ?? const <String>[];
    final directory = await item.trickPlayDirectory.create(recursive: true);
    var worst = FetchOutcome.saved;
    var saved = 0;
    await forEachAtOnce(tiles.indexed, _filesAtOnce, ((int, String) tile) async {
      final (index, url) = tile;
      final outcome = url.isEmpty
          ? FetchOutcome.absent
          : await fetchToFile(
              filesClient,
              Uri.parse(url),
              File(path.joinAll([directory.path, _tileName(index)])),
              run: run,
            );
      if (outcome == FetchOutcome.saved) saved++;
      worst = worst.worst(outcome);
    });
    return (
      trickPlay: response.body?.copyWith(images: [
        if (saved > 0)
          for (var index = 0; index < tiles.length; index++)
            path.joinAll([SyncedItem.trickPlayPath, _tileName(index)]),
      ]),
      outcome: worst,
    );
  }

  String _tileName(int index) => 'tile_$index.jpg';

  Future<ImagesData?> saveImageData(ImagesData? data, Directory saveDirectory) async {
    if (data == null) return data;
    if (!saveDirectory.existsSync()) return data;

    final (primary, thumb, logo) = await (
      urlDataToFileData(data.primary, saveDirectory, primaryFileName),
      urlDataToFileData(data.thumb, saveDirectory, thumbFileName),
      urlDataToFileData(data.logo, saveDirectory, logoFileName),
    ).wait;
    final backdrops = <ImageData?>[];
    for (final backdrop in data.backDrop ?? <ImageData>[]) {
      backdrops.add(await urlDataToFileData(backdrop, saveDirectory, backdropFileName(backdrop)));
    }

    return data.copyWith(
      primary: () => primary,
      thumb: () => thumb,
      logo: () => logo,
      backDrop: () => backdrops.nonNulls.toList(),
    );
  }

  /// The chapter pictures of [item] that still have the server's address.
  Future<({List<Chapter> chapters, FetchOutcome outcome})> fetchChapterImages(SyncedItem item, FetchRun run) async {
    final chapters = [...item.fChapters];
    final waiting = [
      for (final (index, chapter) in chapters.indexed)
        if (chapter.imageUrl.startsWith('http')) index,
    ];
    var worst = FetchOutcome.saved;
    if (waiting.isEmpty) return (chapters: chapters, outcome: worst);
    final directory = Directory(path.joinAll([item.directory.path, SyncedItem.chaptersPath]));
    await directory.create(recursive: true);

    final names = distinctFileNames(chapters.map((chapter) => '${chapter.name.sanitizedFileName}.jpg'));
    await forEachAtOnce(waiting, _filesAtOnce, (index) async {
      final outcome = await fetchToFile(
        filesClient,
        currentServerUrl(chapters[index].imageUrl),
        File(path.joinAll([directory.path, names[index]])),
        run: run,
      );
      if (outcome == FetchOutcome.saved) {
        chapters[index] = chapters[index].copyWith(imageUrl: path.joinAll([SyncedItem.chaptersPath, names[index]]));
      }
      worst = worst.worst(outcome);
    });
    return (chapters: chapters, outcome: worst);
  }

  /// The picture saved as [fileName], or [data] as it was when the server
  /// did not hand it over: its error page used to be saved as the picture,
  /// which then never drew, where the server's copy would have.
  Future<ImageData?> urlDataToFileData(ImageData? data, Directory directory, String fileName) async {
    if (data == null || data.path.isEmpty) return null;
    if (!data.path.startsWith("http")) return data;
    final outcome = await fetchToFile(
      filesClient,
      currentServerUrl(data.path),
      File(path.joinAll([directory.path, fileName])),
    );
    return switch (outcome) {
      FetchOutcome.saved => data.copyWith(path: fileName),
      FetchOutcome.unreachable => throw http.ClientException('Could not fetch $fileName'),
      FetchOutcome.absent || FetchOutcome.refused => data,
    };
  }
}
